LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

LIBRARY work;
USE work.types_pkg.ALL;
USE work.tb_modelo_pkg.ALL;

---------------------------
-- Testbench do BO (caminho de dados) - autoverificavel, SEM usar o BC.
--
-- !! O BO precisa de uma porta 'clk' (ele tem registradores). A entidade
-- !! atual preditor_bo nao tem: adicione  clk : IN STD_LOGIC  e ligue
-- !! clk => clk no port map do BO dentro do preditor_intra.
--
-- Um mini-controlador dentro do testbench percorre os mesmos estados do
-- fsm.md, aplicando a tabela de saida (15 controles) e decidindo a transicao
-- pelos status que o BO devolve (fim_viz, fim_bloco, ultimo_modo). Assim o BO
-- e testado isolado, e qualquer erro aqui nao depende do BC.
--
-- Confere:
--   * status: fim_viz so no 16o ciclo de SOMA_DC; fim_bloco so no 256o pixel;
--     ultimo_modo so no 4o modo
--   * enderecos: SOMA_DC -> end_topo = end_esq = contador de vizinhos;
--     varredura -> end_pixel = k, end_topo = k mod 16 (coluna x),
--     end_esq = k / 16 (linha y)
--   * residuo de cada pixel (GERA_RES), modo_escolhido e sad_min finais
--   * numero de ciclos total (mesmo do toplevel)
---------------------------
ENTITY tb_preditor_bo IS
    GENERIC (
        N_ALEATORIOS : NATURAL := 12
    );
END tb_preditor_bo;

ARCHITECTURE sim OF tb_preditor_bo IS

    CONSTANT T_CLK : TIME := 10 ns;
    CONSTANT LAT_ESPERADA : INTEGER := 1 + LADO + 1 + N_MODOS * (N_PIX + 2) + (N_MODOS - 1) + 1 + N_PIX + 1;

    SIGNAL clk : STD_LOGIC := '0';

    SIGNAL pixel_topo, pixel_esq, pixel_orig, pixel_canto : STD_LOGIC_VECTOR(PIXEL_W_PADRAO - 1 DOWNTO 0);
    SIGNAL end_topo, end_esq : STD_LOGIC_VECTOR(END_VIZ_W_PADRAO - 1 DOWNTO 0);
    SIGNAL end_pixel : STD_LOGIC_VECTOR(END_PIX_W_PADRAO - 1 DOWNTO 0);
    SIGNAL residuo : STD_LOGIC_VECTOR(RESIDUO_W_PADRAO - 1 DOWNTO 0);
    SIGNAL modo_escolhido : STD_LOGIC_VECTOR(MODO_W_PADRAO - 1 DOWNTO 0);
    SIGNAL sad_min : STD_LOGIC_VECTOR(SAD_W_PADRAO - 1 DOWNTO 0);
    SIGNAL fim_viz, fim_bloco, ultimo_modo : STD_LOGIC;

    -- controles BC -> BO, na ordem das colunas do fsm.md:
    -- (14) zera_cont_viz (13) inc_cont_viz (12) sel_viz (11) zera_soma_dc (10) ld_soma_dc
    -- (9) ld_dc (8) zera_cont_pix (7) inc_cont_pix (6) zera_sad (5) ld_sad
    -- (4) set_min_max (3) ld_min (2) zera_modo (1) inc_modo (0) sel_fase
    SIGNAL ctrl : STD_LOGIC_VECTOR(14 DOWNTO 0) := (OTHERS => '0');

    SIGNAL mem_orig : blk_t := (OTHERS => 0);
    SIGNAL mem_topo : viz_t := (OTHERS => 0);
    SIGNAL mem_esq : viz_t := (OTHERS => 0);

    SIGNAL fim_sim : BOOLEAN := FALSE;

    TYPE estado_t IS (IDLE, INIT, SOMA_DC, CALC_DC, INIT_MODO, CALC_SAD, COMPARA, PROX_MODO, INIT_RES, GERA_RES, FIM);

    -- Tabela de saida do fsm.md (sem as colunas residuo_valido e done)
    FUNCTION ctrl_de(e : estado_t) RETURN STD_LOGIC_VECTOR IS
    BEGIN
        CASE e IS
            WHEN IDLE => RETURN "000000000000000";
            WHEN INIT => RETURN "100100000010100";
            WHEN SOMA_DC => RETURN "011010000000000";
            WHEN CALC_DC => RETURN "000001000000000";
            WHEN INIT_MODO => RETURN "000000101000000";
            WHEN CALC_SAD => RETURN "000000010100000";
            WHEN COMPARA => RETURN "000000000001000";
            WHEN PROX_MODO => RETURN "000000000000010";
            WHEN INIT_RES => RETURN "000000100000001";
            WHEN GERA_RES => RETURN "000000010000001";
            WHEN FIM => RETURN "000000000000000";
        END CASE;
    END FUNCTION;

BEGIN

    clk <= NOT clk AFTER T_CLK / 2 WHEN NOT fim_sim ELSE clk;

    u_dut : ENTITY work.preditor_bo
        PORT MAP(
            clk => clk, -- <<< porta a ser adicionada no preditor_bo
            pixel_topo => pixel_topo, pixel_esq => pixel_esq,
            pixel_orig => pixel_orig, pixel_canto => pixel_canto,
            zera_cont_viz => ctrl(14), inc_cont_viz => ctrl(13), sel_viz => ctrl(12),
            zera_soma_dc => ctrl(11), ld_soma_dc => ctrl(10), ld_dc => ctrl(9),
            zera_cont_pix => ctrl(8), inc_cont_pix => ctrl(7),
            zera_sad => ctrl(6), ld_sad => ctrl(5), set_min_max => ctrl(4), ld_min => ctrl(3),
            zera_modo => ctrl(2), inc_modo => ctrl(1), sel_fase => ctrl(0),
            fim_viz => fim_viz, fim_bloco => fim_bloco, ultimo_modo => ultimo_modo,
            end_pixel => end_pixel, end_topo => end_topo, end_esq => end_esq,
            residuo => residuo, modo_escolhido => modo_escolhido, sad_min => sad_min
        );

    -- memorias externas (leitura combinacional)
    pixel_orig <= (OTHERS => 'X') WHEN is_x(end_pixel) ELSE pix_slv(mem_orig(to_integer(unsigned(end_pixel))));
    pixel_topo <= (OTHERS => 'X') WHEN is_x(end_topo) ELSE pix_slv(mem_topo(to_integer(unsigned(end_topo))));
    pixel_esq <= (OTHERS => 'X') WHEN is_x(end_esq) ELSE pix_slv(mem_esq(to_integer(unsigned(end_esq))));

    p_teste : PROCESS

        CONSTANT MAX_MSG : INTEGER := 25; -- maximo de mensagens de falha impressas
        VARIABLE erros : INTEGER := 0;
        VARIABLE blocos : INTEGER := 0;
        VARIABLE s1 : POSITIVE := 1126;
        VARIABLE s2 : POSITIVE := 2026;

        VARIABLE o : blk_t;
        VARIABLE t, e : viz_t;
        VARIABLE c : INTEGER;

        PROCEDURE falha(msg : STRING) IS
        BEGIN
            erros := erros + 1;
            IF erros <= MAX_MSG THEN
                REPORT "FALHA: " & msg SEVERITY error;
            ELSIF erros = MAX_MSG + 1 THEN
                REPORT "... demais falhas omitidas (so o total sera mostrado no final)" SEVERITY error;
            END IF;
        END PROCEDURE;

        FUNCTION bit_ok(s : STD_LOGIC) RETURN BOOLEAN IS
        BEGIN
            RETURN s = '0' OR s = '1';
        END FUNCTION;

        PROCEDURE executa(nome : STRING; VARIABLE ob : IN blk_t; VARIABLE tb, eb : IN viz_t; cb : INTEGER) IS
            VARIABLE esp : resultado_t;
            VARIABLE st, prox : estado_t;
            VARIABLE ciclo : INTEGER := 0;
            VARIABLE k : INTEGER := 0; -- indice dentro do estado atual
            VARIABLE modo_atual : INTEGER := 0; -- modo sendo avaliado (0..3)
            VARIABLE erros_antes : INTEGER := erros;
            VARIABLE fv, fb, um : STD_LOGIC;
        BEGIN
            esp := modelo(ob, tb, eb, cb);
            mem_orig <= ob;
            mem_topo <= tb;
            mem_esq <= eb;
            pixel_canto <= pix_slv(cb);

            -- alguns ciclos parado (controles todos em 0)
            ctrl <= ctrl_de(IDLE);
            FOR i IN 1 TO 3 LOOP
                WAIT UNTIL rising_edge(clk);
            END LOOP;

            st := INIT;
            LOOP
                ciclo := ciclo + 1;
                ctrl <= ctrl_de(st);
                WAIT UNTIL falling_edge(clk); -- meio do ciclo: tudo estavel
                fv := fim_viz;
                fb := fim_bloco;
                um := ultimo_modo;

                -- ---------- verificacoes por estado ----------
                CASE st IS
                    WHEN SOMA_DC =>
                        IF NOT bit_ok(fv) THEN
                            falha(nome & ": fim_viz indefinido em SOMA_DC (k=" & INTEGER'image(k) & ")");
                        ELSIF (fv = '1') /= (k = LADO - 1) THEN
                            falha(nome & ": fim_viz=" & STD_LOGIC'image(fv) & " em SOMA_DC k=" & INTEGER'image(k) &
                            " (deveria ser 1 so em k=" & INTEGER'image(LADO - 1) & ")");
                        END IF;
                        IF is_x(end_topo) OR to_integer(unsigned(end_topo)) /= k THEN
                            falha(nome & ": end_topo /= " & INTEGER'image(k) & " em SOMA_DC");
                        END IF;
                        IF is_x(end_esq) OR to_integer(unsigned(end_esq)) /= k THEN
                            falha(nome & ": end_esq /= " & INTEGER'image(k) & " em SOMA_DC");
                        END IF;

                    WHEN CALC_SAD | GERA_RES =>
                        IF NOT bit_ok(fb) THEN
                            falha(nome & ": fim_bloco indefinido (k=" & INTEGER'image(k) & ")");
                        ELSIF (fb = '1') /= (k = N_PIX - 1) THEN
                            falha(nome & ": fim_bloco=" & STD_LOGIC'image(fb) & " no pixel " & INTEGER'image(k) &
                            " (deveria ser 1 so em " & INTEGER'image(N_PIX - 1) & ")");
                        END IF;
                        IF is_x(end_pixel) OR to_integer(unsigned(end_pixel)) /= k THEN
                            falha(nome & ": end_pixel /= " & INTEGER'image(k));
                        END IF;
                        IF is_x(end_topo) OR to_integer(unsigned(end_topo)) /= k MOD LADO THEN
                            falha(nome & ": end_topo /= x=" & INTEGER'image(k MOD LADO) & " no pixel " & INTEGER'image(k));
                        END IF;
                        IF is_x(end_esq) OR to_integer(unsigned(end_esq)) /= k / LADO THEN
                            falha(nome & ": end_esq /= y=" & INTEGER'image(k / LADO) & " no pixel " & INTEGER'image(k));
                        END IF;
                        IF st = GERA_RES THEN
                            IF is_x(residuo) THEN
                                falha(nome & ": residuo com X no pixel " & INTEGER'image(k));
                            ELSIF to_integer(signed(residuo)) /= esp.residuo(k) THEN
                                falha(nome & ": residuo[" & INTEGER'image(k) & "] = " &
                                INTEGER'image(to_integer(signed(residuo))) & ", esperado " & INTEGER'image(esp.residuo(k)));
                            END IF;
                        END IF;

                    WHEN COMPARA | PROX_MODO =>
                        IF NOT bit_ok(um) THEN
                            falha(nome & ": ultimo_modo indefinido em " & estado_t'image(st));
                        ELSIF (um = '1') /= (modo_atual = N_MODOS - 1) THEN
                            falha(nome & ": ultimo_modo=" & STD_LOGIC'image(um) & " no modo " & INTEGER'image(modo_atual));
                        END IF;

                    WHEN FIM =>
                        IF is_x(modo_escolhido) OR to_integer(unsigned(modo_escolhido)) /= esp.modo THEN
                            falha(nome & ": modo_escolhido final /= " & INTEGER'image(esp.modo));
                        END IF;
                        IF is_x(sad_min) OR to_integer(unsigned(sad_min)) /= esp.sad THEN
                            falha(nome & ": sad_min final /= " & INTEGER'image(esp.sad) & " (veio " &
                            INTEGER'image(to_integer(unsigned(sad_min))) & ")");
                        END IF;

                    WHEN OTHERS => NULL;
                END CASE;

                -- sad_min e modo_escolhido tambem durante a geracao dos residuos
                IF st = GERA_RES THEN
                    IF is_x(modo_escolhido) OR to_integer(unsigned(modo_escolhido)) /= esp.modo THEN
                        falha(nome & ": modo_escolhido /= " & INTEGER'image(esp.modo) & " em GERA_RES");
                    END IF;
                END IF;

                EXIT WHEN st = FIM;

                -- ---------- proximo estado (mesma tabela de transicoes do fsm.md) ----------
                prox := st;
                CASE st IS
                    WHEN IDLE => prox := INIT;
                    WHEN INIT => prox := SOMA_DC;
                    WHEN SOMA_DC => IF fv = '1' THEN prox := CALC_DC; END IF;
                    WHEN CALC_DC => prox := INIT_MODO;
                    WHEN INIT_MODO => prox := CALC_SAD;
                    WHEN CALC_SAD => IF fb = '1' THEN prox := COMPARA; END IF;
                    WHEN COMPARA => IF um = '1' THEN prox := INIT_RES; ELSE prox := PROX_MODO; END IF;
                    WHEN PROX_MODO => prox := INIT_MODO;
                    WHEN INIT_RES => prox := GERA_RES;
                    WHEN GERA_RES => IF fb = '1' THEN prox := FIM; END IF;
                    WHEN FIM => prox := IDLE;
                END CASE;

                IF prox = st THEN
                    k := k + 1;
                ELSE
                    k := 0;
                END IF;
                IF st = PROX_MODO THEN
                    modo_atual := modo_atual + 1;
                END IF;
                IF ciclo > LAT_ESPERADA + 50 THEN
                    falha(nome & ": TIMEOUT - a FSM do testbench nao chegou ao FIM (status do BO travado?)");
                    REPORT "Abortando: a FSM travou. Confira se o BO esta implementado, se tem a porta clk e se os status fim_viz/fim_bloco/ultimo_modo sao gerados." SEVERITY failure;
                    EXIT;
                END IF;
                st := prox;
                WAIT UNTIL rising_edge(clk);
            END LOOP;

            IF st = FIM AND ciclo /= LAT_ESPERADA THEN
                falha(nome & ": FIM no ciclo " & INTEGER'image(ciclo) & ", esperado " & INTEGER'image(LAT_ESPERADA));
            END IF;

            -- FIM -> IDLE
            WAIT UNTIL rising_edge(clk);
            ctrl <= ctrl_de(IDLE);

            blocos := blocos + 1;
            IF erros = erros_antes THEN
                REPORT "[OK] " & nome & "  (modo=" & INTEGER'image(esp.modo) & ", sad_min=" & INTEGER'image(esp.sad) & ")" SEVERITY note;
            END IF;
        END PROCEDURE;

        PROCEDURE rnd_viz(VARIABLE v : OUT viz_t; lo, hi : INTEGER) IS
            VARIABLE x : INTEGER;
        BEGIN
            FOR i IN 0 TO LADO - 1 LOOP
                rnd(s1, s2, lo, hi, x);
                v(i) := x;
            END LOOP;
        END PROCEDURE;

        PROCEDURE const_viz(VARIABLE v : OUT viz_t; k : INTEGER) IS
        BEGIN
            FOR i IN 0 TO LADO - 1 LOOP
                v(i) := k;
            END LOOP;
        END PROCEDURE;

        PROCEDURE const_blk(VARIABLE b : OUT blk_t; k : INTEGER) IS
        BEGIN
            FOR i IN 0 TO N_PIX - 1 LOOP
                b(i) := k;
            END LOOP;
        END PROCEDURE;

        PROCEDURE blk_de_modo(VARIABLE b : OUT blk_t; m : INTEGER; VARIABLE tb, eb : IN viz_t; cb : INTEGER; ruido : INTEGER) IS
            VARIABLE pp : params_t;
            VARIABLE n : INTEGER := 0;
        BEGIN
            pp := calc_params(tb, eb, cb);
            FOR i IN 0 TO N_PIX - 1 LOOP
                IF ruido > 0 THEN
                    rnd(s1, s2, - ruido, ruido, n);
                END IF;
                b(i) := clip1(pred_pixel(m, i MOD LADO, i / LADO, tb, eb, pp) + n);
            END LOOP;
        END PROCEDURE;

    BEGIN
        pixel_canto <= (OTHERS => '0');
        WAIT FOR 3 * T_CLK;

        -- constante: empate geral -> V
        const_viz(t, 128);
        const_viz(e, 128);
        const_blk(o, 128);
        executa("BO1 constante 128", o, t, e, 128);

        -- SAD maximo
        const_viz(t, 255);
        const_viz(e, 255);
        const_blk(o, 0);
        executa("BO2 SAD maximo", o, t, e, 255);

        -- um bloco perfeito para cada modo
        FOR m IN 0 TO N_MODOS - 1 LOOP
            rnd_viz(t, 0, 255);
            rnd_viz(e, 0, 255);
            rnd(s1, s2, 0, 255, c);
            blk_de_modo(o, m, t, e, c, 0);
            executa("BO modo " & INTEGER'image(m) & " perfeito", o, t, e, c);
        END LOOP;

        -- Plano com saturacao dos dois lados
        FOR j IN 0 TO LADO - 1 LOOP
            t(j) := 17 * j;
            e(j) := 255 - 17 * j;
        END LOOP;
        c := 0;
        blk_de_modo(o, 3, t, e, c, 0);
        executa("BO Plano saturando (H>0, V<0)", o, t, e, c);

        -- aleatorios
        FOR i IN 0 TO N_ALEATORIOS - 1 LOOP
            rnd_viz(t, 0, 255);
            rnd_viz(e, 0, 255);
            rnd(s1, s2, 0, 255, c);
            blk_de_modo(o, i MOD N_MODOS, t, e, c, 1 + (i MOD 6));
            executa("BO aleatorio " & INTEGER'image(i), o, t, e, c);
        END LOOP;

        REPORT INTEGER'image(blocos) & " blocos simulados no BO." SEVERITY note;
        IF erros = 0 THEN
            REPORT "tb_preditor_bo: TODOS OS TESTES PASSARAM" SEVERITY note;
        ELSE
            REPORT "tb_preditor_bo: " & INTEGER'image(erros) & " FALHA(S)" SEVERITY failure;
        END IF;
        fim_sim <= TRUE;
        WAIT;
    END PROCESS p_teste;

END ARCHITECTURE sim;
