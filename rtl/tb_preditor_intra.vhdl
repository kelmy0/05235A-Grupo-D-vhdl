LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

LIBRARY work;
USE work.types_pkg.ALL;
USE work.tb_modelo_pkg.ALL;

---------------------------
-- Testbench do TOPLEVEL (preditor_intra) - autoverificavel.
--
-- * As 3 memorias externas sao modeladas aqui com leitura COMBINACIONAL
--   (o dado aparece no mesmo ciclo em que o endereco e apresentado), como no
--   README. O canto entra direto por pixel_canto.
-- * Cada bloco e comparado com o modelo de referencia (tb_modelo_pkg):
--     - modo_escolhido e sad_min (durante GERA_RES, no 'done' e depois dele)
--     - os 256 residuos, na ordem, linha a linha, so quando residuo_valido=1
--     - residuo_valido: 256 ciclos seguidos, e 'done' logo no ciclo seguinte
--     - latencia: 'done' no ciclo 1311 contado a partir da borda do start
--     - depois do 'done': done=0, residuo_valido=0, modo/sad_min mantidos
-- * Casos dirigidos (constante, V, H, DC, Plano, Plano com saturacao, empates,
--   SAD maximo) + blocos aleatorios + reset no meio do processamento.
-- * Larguras de todos os sinais vem de types_pkg (valores *_PADRAO).
---------------------------
ENTITY tb_preditor_intra IS
    GENERIC (
        N_ALEATORIOS : natural := 24 -- quantidade de blocos aleatorios por categoria
    );
END tb_preditor_intra;

ARCHITECTURE sim OF tb_preditor_intra IS

    CONSTANT T_CLK : time := 10 ns;

    -- ciclos entre a borda que captura 'start' e o ciclo em que 'done' = '1'
    -- (INIT conta como ciclo 1):
    --   INIT 1 + SOMA_DC 16 + CALC_DC 1 + 4 x (INIT_MODO 1 + CALC_SAD 256 + COMPARA 1)
    --   + 3 x PROX_MODO + INIT_RES 1 + GERA_RES 256 + FIM 1 = 1311
    CONSTANT LAT_ESPERADA : integer := 1 + LADO + 1 + N_MODOS * (N_PIX + 2) + (N_MODOS - 1) + 1 + N_PIX + 1;
    CONSTANT TIMEOUT_CICLOS : integer := LAT_ESPERADA + 200;

    SIGNAL clk : std_logic := '0';
    SIGNAL reset : std_logic := '1';
    SIGNAL start : std_logic := '0';

    SIGNAL pixel_topo, pixel_esq, pixel_orig, pixel_canto : std_logic_vector(PIXEL_W_PADRAO - 1 DOWNTO 0);
    SIGNAL end_topo, end_esq : std_logic_vector(END_VIZ_W_PADRAO - 1 DOWNTO 0);
    SIGNAL end_pixel : std_logic_vector(END_PIX_W_PADRAO - 1 DOWNTO 0);
    SIGNAL residuo : std_logic_vector(RESIDUO_W_PADRAO - 1 DOWNTO 0);
    SIGNAL residuo_valido : std_logic;
    SIGNAL modo_escolhido : std_logic_vector(MODO_W_PADRAO - 1 DOWNTO 0);
    SIGNAL sad_min : std_logic_vector(SAD_W_PADRAO - 1 DOWNTO 0);
    SIGNAL done : std_logic;

    -- conteudo das memorias externas
    SIGNAL mem_orig : blk_t := (OTHERS => 0);
    SIGNAL mem_topo : viz_t := (OTHERS => 0);
    SIGNAL mem_esq : viz_t := (OTHERS => 0);

    SIGNAL fim_sim : boolean := FALSE;

BEGIN

    clk <= NOT clk AFTER T_CLK / 2 WHEN NOT fim_sim ELSE
           clk;

    ---------------------------
    -- DUT
    ---------------------------
    u_dut : ENTITY work.preditor_intra
        PORT MAP(
            clk => clk, reset => reset, start => start,
            pixel_topo => pixel_topo, pixel_esq => pixel_esq,
            pixel_orig => pixel_orig, pixel_canto => pixel_canto,
            end_topo => end_topo, end_esq => end_esq, end_pixel => end_pixel,
            residuo => residuo, residuo_valido => residuo_valido,
            modo_escolhido => modo_escolhido, sad_min => sad_min, done => done
        );

    ---------------------------
    -- Memorias externas: leitura combinacional
    ---------------------------
    pixel_orig <= (OTHERS => 'X') WHEN is_x(end_pixel) ELSE
                  pix_slv(mem_orig(to_integer(unsigned(end_pixel))));
    pixel_topo <= (OTHERS => 'X') WHEN is_x(end_topo) ELSE
                  pix_slv(mem_topo(to_integer(unsigned(end_topo))));
    pixel_esq <= (OTHERS => 'X') WHEN is_x(end_esq) ELSE
                 pix_slv(mem_esq(to_integer(unsigned(end_esq))));

    ---------------------------
    -- Estimulo + verificacao
    ---------------------------
    p_teste : PROCESS

        CONSTANT MAX_MSG : integer := 25; -- maximo de mensagens de falha impressas
        VARIABLE erros : integer := 0;
        VARIABLE blocos : integer := 0;
        VARIABLE s1 : positive := 20261126;
        VARIABLE s2 : positive := 5235;

        -- bloco em montagem
        VARIABLE o : blk_t;
        VARIABLE t, e : viz_t;
        VARIABLE c : integer;
        VARIABLE r : integer;
        VARIABLE p : params_t;

        PROCEDURE falha(msg : string) IS
        BEGIN
            erros := erros + 1;
            IF erros <= MAX_MSG THEN
                REPORT "FALHA: " & msg SEVERITY error;
            ELSIF erros = MAX_MSG + 1 THEN
                REPORT "... demais falhas omitidas (so o total sera mostrado no final)" SEVERITY error;
            END IF;
        END PROCEDURE;

        PROCEDURE carrega(VARIABLE ob : IN blk_t; VARIABLE tb, eb : IN viz_t; cb : integer) IS
        BEGIN
            mem_orig <= ob;
            mem_topo <= tb;
            mem_esq <= eb;
            pixel_canto <= pix_slv(cb);
        END PROCEDURE;

        -- Executa um bloco completo e confere tudo contra o modelo.
        PROCEDURE executa(nome : string; VARIABLE ob : IN blk_t; VARIABLE tb, eb : IN viz_t; cb : integer) IS
            VARIABLE esp : resultado_t;
            VARIABLE ciclo, idx, n_val, prim_val, ult_val : integer;
            VARIABLE ok_bloco : boolean := TRUE;
            VARIABLE erros_antes : integer;
        BEGIN
            erros_antes := erros;
            esp := modelo(ob, tb, eb, cb);
            carrega(ob, tb, eb, cb);

            WAIT UNTIL falling_edge(clk);
            IF done /= '0' OR residuo_valido /= '0' THEN
                falha(nome & ": done/residuo_valido nao estao em 0 antes do start");
            END IF;

            start <= '1';
            WAIT UNTIL rising_edge(clk); -- FSM captura start e vai para INIT
            WAIT UNTIL falling_edge(clk); -- meio do ciclo 1 (INIT)
            start <= '0';

            ciclo := 1;
            idx := 0;
            n_val := 0;
            prim_val := -1;
            ult_val := -1;

            LOOP
                IF residuo_valido = '1' THEN
                    IF n_val = 0 THEN
                        prim_val := ciclo;
                    ELSIF ult_val /= ciclo - 1 THEN
                        falha(nome & ": residuo_valido nao e contiguo (ciclo " & integer'image(ciclo) & ")");
                    END IF;
                    ult_val := ciclo;
                    n_val := n_val + 1;

                    IF idx >= N_PIX THEN
                        falha(nome & ": mais de " & integer'image(N_PIX) & " residuos validos");
                    ELSIF is_x(residuo) THEN
                        falha(nome & ": residuo com X no pixel " & integer'image(idx));
                    ELSIF to_integer(signed(residuo)) /= esp.residuo(idx) THEN
                        falha(nome & ": residuo[" & integer'image(idx) & "] (y=" & integer'image(idx / LADO) &
                        ", x=" & integer'image(idx MOD LADO) & ") = " & integer'image(to_integer(signed(residuo))) &
                        ", esperado " & integer'image(esp.residuo(idx)));
                    END IF;
                    idx := idx + 1;

                    IF is_x(modo_escolhido) OR to_integer(unsigned(modo_escolhido)) /= esp.modo THEN
                        falha(nome & ": modo_escolhido durante GERA_RES diferente do esperado (" & integer'image(esp.modo) & ")");
                    END IF;
                    IF is_x(sad_min) OR to_integer(unsigned(sad_min)) /= esp.sad THEN
                        falha(nome & ": sad_min durante GERA_RES diferente do esperado (" & integer'image(esp.sad) & ")");
                    END IF;
                    IF done = '1' THEN
                        falha(nome & ": done junto com residuo_valido");
                    END IF;
                END IF;

                EXIT WHEN done = '1';
                IF ciclo >= TIMEOUT_CICLOS THEN
                    falha(nome & ": TIMEOUT - 'done' nao veio em " & integer'image(TIMEOUT_CICLOS) & " ciclos");
                    REPORT "Abortando: a FSM travou. Confira se o BO esta implementado, se tem a porta clk e se os status fim_viz/fim_bloco/ultimo_modo sao gerados." SEVERITY failure;
                    EXIT;
                END IF;
                WAIT UNTIL falling_edge(clk);
                ciclo := ciclo + 1;
            END LOOP;

            IF done = '1' THEN
                IF ciclo /= LAT_ESPERADA THEN
                    falha(nome & ": 'done' no ciclo " & integer'image(ciclo) & ", esperado " & integer'image(LAT_ESPERADA));
                END IF;
                IF n_val /= N_PIX THEN
                    falha(nome & ": " & integer'image(n_val) & " residuos validos, esperado " & integer'image(N_PIX));
                END IF;
                IF ult_val /= ciclo - 1 THEN
                    falha(nome & ": 'done' deveria vir logo depois do ultimo residuo_valido");
                END IF;
                IF is_x(modo_escolhido) OR to_integer(unsigned(modo_escolhido)) /= esp.modo THEN
                    falha(nome & ": modo_escolhido no done diferente do esperado (" & integer'image(esp.modo) & ")");
                END IF;
                IF is_x(sad_min) OR to_integer(unsigned(sad_min)) /= esp.sad THEN
                    falha(nome & ": sad_min no done diferente do esperado (" & integer'image(esp.sad) & ")");
                END IF;

                -- ciclo seguinte: volta ao IDLE, resultados mantidos
                WAIT UNTIL falling_edge(clk);
                IF done /= '0' THEN
                    falha(nome & ": done durou mais de 1 ciclo");
                END IF;
                IF residuo_valido /= '0' THEN
                    falha(nome & ": residuo_valido ativo depois do done");
                END IF;
                IF is_x(modo_escolhido) OR to_integer(unsigned(modo_escolhido)) /= esp.modo THEN
                    falha(nome & ": modo_escolhido nao foi mantido apos o done");
                END IF;
                IF is_x(sad_min) OR to_integer(unsigned(sad_min)) /= esp.sad THEN
                    falha(nome & ": sad_min nao foi mantido apos o done");
                END IF;
            END IF;

            blocos := blocos + 1;
            IF erros = erros_antes THEN
                REPORT "[OK] " & nome & "  (modo=" & integer'image(esp.modo) & ", sad_min=" & integer'image(esp.sad) & ")" SEVERITY note;
            END IF;
        END PROCEDURE;

        ---------------------------
        -- Geradores de blocos
        ---------------------------
        PROCEDURE rnd_viz(VARIABLE v : OUT viz_t; lo, hi : integer) IS
            VARIABLE x : integer;
        BEGIN
            FOR i IN 0 TO LADO - 1 LOOP
                rnd(s1, s2, lo, hi, x);
                v(i) := x;
            END LOOP;
        END PROCEDURE;

        PROCEDURE const_viz(VARIABLE v : OUT viz_t; k : integer) IS
        BEGIN
            FOR i IN 0 TO LADO - 1 LOOP
                v(i) := k;
            END LOOP;
        END PROCEDURE;

        PROCEDURE const_blk(VARIABLE b : OUT blk_t; k : integer) IS
        BEGIN
            FOR i IN 0 TO N_PIX - 1 LOOP
                b(i) := k;
            END LOOP;
        END PROCEDURE;

        PROCEDURE rnd_blk(VARIABLE b : OUT blk_t; lo, hi : integer) IS
            VARIABLE x : integer;
        BEGIN
            FOR i IN 0 TO N_PIX - 1 LOOP
                rnd(s1, s2, lo, hi, x);
                b(i) := x;
            END LOOP;
        END PROCEDURE;

        -- orig = predicao do modo m (+ ruido em [-ruido, +ruido], saturado)
        PROCEDURE blk_de_modo(VARIABLE b : OUT blk_t; m : integer; VARIABLE tb, eb : IN viz_t; cb : integer; ruido : integer) IS
            VARIABLE pp : params_t;
            VARIABLE n : integer := 0;
        BEGIN
            pp := calc_params(tb, eb, cb);
            FOR i IN 0 TO N_PIX - 1 LOOP
                IF ruido > 0 THEN
                    rnd(s1, s2, -ruido, ruido, n);
                END IF;
                b(i) := clip1(pred_pixel(m, i MOD LADO, i / LADO, tb, eb, pp) + n);
            END LOOP;
        END PROCEDURE;

    BEGIN
        reset <= '1';
        start <= '0';
        pixel_canto <= (OTHERS => '0');
        WAIT FOR 3 * T_CLK;
        WAIT UNTIL falling_edge(clk);
        reset <= '0';
        WAIT FOR 2 * T_CLK;

        REPORT "Latencia esperada start->done: " & integer'image(LAT_ESPERADA) & " ciclos" SEVERITY note;

        ---------------------------
        -- A) Casos dirigidos
        ---------------------------
        -- A1: tudo constante -> todos os modos empatam em SAD 0 -> fica o primeiro (V)
        const_viz(t, 128);
        const_viz(e, 128);
        const_blk(o, 128);
        executa("A1 constante 128 (empate geral -> V)", o, t, e, 128);

        -- A2: SAD maximo (65280) - confere largura do SAD e inicializacao do minimo
        const_viz(t, 255);
        const_viz(e, 255);
        const_blk(o, 0);
        executa("A2 SAD maximo (orig=0, vizinhos=255)", o, t, e, 255);

        -- A3: tudo zero
        const_viz(t, 0);
        const_viz(e, 0);
        const_blk(o, 0);
        executa("A3 tudo zero", o, t, e, 0);

        -- A4: tudo 255 (residuo 0)
        const_viz(t, 255);
        const_viz(e, 255);
        const_blk(o, 255);
        executa("A4 tudo 255", o, t, e, 255);

        -- A5: Vertical perfeito
        rnd_viz(t, 0, 255);
        rnd_viz(e, 0, 255);
        r := 0;
        rnd(s1, s2, 0, 255, r);
        c := r;
        blk_de_modo(o, 0, t, e, c, 0);
        executa("A5 Vertical perfeito", o, t, e, c);

        -- A6: Horizontal perfeito
        rnd_viz(t, 0, 255);
        rnd_viz(e, 0, 255);
        rnd(s1, s2, 0, 255, c);
        blk_de_modo(o, 1, t, e, c, 0);
        executa("A6 Horizontal perfeito", o, t, e, c);

        -- A7: DC perfeito
        rnd_viz(t, 0, 255);
        rnd_viz(e, 0, 255);
        rnd(s1, s2, 0, 255, c);
        blk_de_modo(o, 2, t, e, c, 0);
        executa("A7 DC perfeito", o, t, e, c);

        -- A8: Plano perfeito, degrade suave
        FOR j IN 0 TO LADO - 1 LOOP
            t(j) := 40 + 4 * j;
            e(j) := 60 + 3 * j;
        END LOOP;
        c := 36;
        blk_de_modo(o, 3, t, e, c, 0);
        executa("A8 Plano perfeito (degrade suave)", o, t, e, c);

        -- A9: Plano com saturacao em 255 (inclinacao forte para cima)
        FOR j IN 0 TO LADO - 1 LOOP
            t(j) := 17 * j;
            e(j) := 17 * j;
        END LOOP;
        c := 0;
        blk_de_modo(o, 3, t, e, c, 0);
        executa("A9 Plano saturando em 255", o, t, e, c);

        -- A10: Plano com saturacao em 0 (inclinacao forte para baixo)
        FOR j IN 0 TO LADO - 1 LOOP
            t(j) := 255 - 17 * j;
            e(j) := 255 - 17 * j;
        END LOOP;
        c := 255;
        blk_de_modo(o, 3, t, e, c, 0);
        executa("A10 Plano saturando em 0", o, t, e, c);

        -- A11: Plano com inclinacoes opostas (H>0, V<0) e ruido
        FOR j IN 0 TO LADO - 1 LOOP
            t(j) := 20 + 12 * j;
            e(j) := 230 - 12 * j;
        END LOOP;
        c := 128;
        blk_de_modo(o, 3, t, e, c, 4);
        executa("A11 Plano H>0 / V<0 com ruido", o, t, e, c);

        -- A12: empate V = H = DC (vizinhos constantes iguais, canto diferente)
        const_viz(t, 100);
        const_viz(e, 100);
        c := 0;
        rnd_blk(o, 90, 110);
        executa("A12 empate V=H=DC, Plano diferente", o, t, e, c);

        -- A13: vizinhos e orig todos iguais (empate geral, canto igual)
        const_viz(t, 100);
        const_viz(e, 100);
        c := 100;
        const_blk(o, 100);
        executa("A13 vizinhos = orig = 100 (empate geral)", o, t, e, c);

        -- A14: so o canto importa para o Plano
        const_viz(t, 50);
        const_viz(e, 50);
        c := 255;
        blk_de_modo(o, 3, t, e, c, 0);
        executa("A14 canto extremo (255) com vizinhos 50", o, t, e, c);

        -- A15: SAD logo apos um SAD pequeno (set_min_max a cada bloco)
        const_viz(t, 10);
        const_viz(e, 10);
        const_blk(o, 10);
        executa("A15a bloco com SAD 0", o, t, e, 10);
        const_blk(o, 200);
        executa("A15b em seguida SAD grande (min deve ser reinicializado)", o, t, e, 10);

        ---------------------------
        -- B) Aleatorios: orig = predicao de um modo + ruido
        ---------------------------
        FOR i IN 0 TO N_ALEATORIOS - 1 LOOP
            rnd_viz(t, 0, 255);
            rnd_viz(e, 0, 255);
            rnd(s1, s2, 0, 255, c);
            blk_de_modo(o, i MOD N_MODOS, t, e, c, 1 + (i MOD 6));
            executa("B" & integer'image(i) & " modo-alvo " & integer'image(i MOD N_MODOS) & " + ruido", o, t, e, c);
        END LOOP;

        -- B2: vizinhos suaves (mais proximos de blocos reais), orig suave
        FOR i IN 0 TO N_ALEATORIOS - 1 LOOP
            rnd(s1, s2, 40, 200, c);
            rnd_viz(t, c - 20, c + 20);
            rnd_viz(e, c - 20, c + 20);
            rnd_blk(o, c - 25, c + 25);
            executa("C" & integer'image(i) & " suave", o, t, e, c);
        END LOOP;

        -- B3: totalmente aleatorios
        FOR i IN 0 TO N_ALEATORIOS / 2 - 1 LOOP
            rnd_viz(t, 0, 255);
            rnd_viz(e, 0, 255);
            rnd_blk(o, 0, 255);
            rnd(s1, s2, 0, 255, c);
            executa("D" & integer'image(i) & " ruido total", o, t, e, c);
        END LOOP;

        ---------------------------
        -- E) Reset no meio do processamento
        ---------------------------
        rnd_viz(t, 0, 255);
        rnd_viz(e, 0, 255);
        rnd(s1, s2, 0, 255, c);
        blk_de_modo(o, 3, t, e, c, 2);
        carrega(o, t, e, c);
        WAIT UNTIL falling_edge(clk);
        start <= '1';
        WAIT UNTIL falling_edge(clk);
        start <= '0';
        FOR i IN 1 TO 700 LOOP -- cai no meio de um dos modos
            WAIT UNTIL falling_edge(clk);
        END LOOP;
        reset <= '1'; -- assincrono
        WAIT FOR 1 ns;
        IF done /= '0' OR residuo_valido /= '0' THEN
            falha("E1: done/residuo_valido nao foram a 0 com o reset");
        END IF;
        WAIT FOR 3 * T_CLK;
        reset <= '0';
        FOR i IN 1 TO 60 LOOP
            WAIT UNTIL falling_edge(clk);
            IF done /= '0' OR residuo_valido /= '0' THEN
                falha("E1: atividade depois do reset sem start");
            END IF;
        END LOOP;
        executa("E1 bloco apos reset no meio do processamento", o, t, e, c);

        -- E2: reset durante a geracao de residuos
        rnd_viz(t, 0, 255);
        rnd_viz(e, 0, 255);
        rnd(s1, s2, 0, 255, c);
        blk_de_modo(o, 0, t, e, c, 3);
        carrega(o, t, e, c);
        WAIT UNTIL falling_edge(clk);
        start <= '1';
        WAIT UNTIL falling_edge(clk);
        start <= '0';
        FOR i IN 1 TO LAT_ESPERADA - 100 LOOP
            WAIT UNTIL falling_edge(clk);
        END LOOP;
        IF residuo_valido /= '1' THEN
            falha("E2: esperava estar em GERA_RES neste ponto");
        END IF;
        reset <= '1';
        WAIT FOR 1 ns;
        IF done /= '0' OR residuo_valido /= '0' THEN
            falha("E2: done/residuo_valido nao foram a 0 com o reset");
        END IF;
        WAIT FOR 2 * T_CLK;
        reset <= '0';
        WAIT UNTIL falling_edge(clk);
        executa("E2 bloco apos reset durante GERA_RES", o, t, e, c);

        ---------------------------
        -- Resumo
        ---------------------------
        REPORT integer'image(blocos) & " blocos simulados." SEVERITY note;
        IF erros = 0 THEN
            REPORT "tb_preditor_intra: TODOS OS TESTES PASSARAM" SEVERITY note;
        ELSE
            REPORT "tb_preditor_intra: " & integer'image(erros) & " FALHA(S)" SEVERITY failure;
        END IF;
        fim_sim <= TRUE;
        WAIT;
    END PROCESS p_teste;

END ARCHITECTURE sim;