LIBRARY ieee;
USE ieee.std_logic_1164.ALL;

---------------------------
-- Testbench do BC (FSM Moore) - autoverificavel.
-- Expectativas tiradas da tabela de transicoes e da tabela de saida do fsm.md:
--   1) reset assincrono leva a IDLE (sem precisar de clock)
--   2) caminho completo com todos os lacos (SOMA_DC, CALC_SAD, GERA_RES)
--      e com os dois ramos do COMPARA (PROX_MODO e INIT_RES)
--   3) saidas de cada estado = tabela de saida (17 sinais)
--   4) propriedade Moore: mudar as entradas no meio do ciclo nao muda as saidas
--   5) entradas irrelevantes em cada estado (start fora do IDLE, status fora de lugar)
--   6) reset assincrono a partir de cada um dos 11 estados
---------------------------
ENTITY tb_preditor_bc IS
END tb_preditor_bc;

ARCHITECTURE sim OF tb_preditor_bc IS

    CONSTANT T_CLK : time := 10 ns;

    -- Vetor de saidas, na ordem das colunas da tabela do fsm.md:
    -- zera_cont_viz, inc_cont_viz, sel_viz, zera_soma_dc, ld_soma_dc, ld_dc,
    -- zera_cont_pix, inc_cont_pix, zera_sad, ld_sad, set_min_max, ld_min,
    -- zera_modo, inc_modo, sel_fase, residuo_valido, done
    SUBTYPE saidas_t IS std_logic_vector(16 DOWNTO 0);

    CONSTANT S_IDLE : saidas_t := "00000000000000000";
    CONSTANT S_INIT : saidas_t := "10010000001010000";
    CONSTANT S_SOMA_DC : saidas_t := "01101000000000000";
    CONSTANT S_CALC_DC : saidas_t := "00000100000000000";
    CONSTANT S_INIT_MODO : saidas_t := "00000010100000000";
    CONSTANT S_CALC_SAD : saidas_t := "00000001010000000";
    CONSTANT S_COMPARA : saidas_t := "00000000000100000";
    CONSTANT S_PROX_MODO : saidas_t := "00000000000001000";
    CONSTANT S_INIT_RES : saidas_t := "00000010000000100";
    CONSTANT S_GERA_RES : saidas_t := "00000001000000110";
    CONSTANT S_FIM : saidas_t := "00000000000000001";

    SIGNAL clk : std_logic := '0';
    SIGNAL reset : std_logic := '1';
    SIGNAL start : std_logic := '0';
    SIGNAL fim_viz : std_logic := '0';
    SIGNAL fim_bloco : std_logic := '0';
    SIGNAL ultimo_modo : std_logic := '0';

    SIGNAL zera_cont_viz, inc_cont_viz, sel_viz : std_logic;
    SIGNAL zera_soma_dc, ld_soma_dc, ld_dc : std_logic;
    SIGNAL zera_cont_pix, inc_cont_pix : std_logic;
    SIGNAL zera_sad, ld_sad, set_min_max, ld_min : std_logic;
    SIGNAL zera_modo, inc_modo, sel_fase : std_logic;
    SIGNAL residuo_valido, done : std_logic;

    SIGNAL saidas : saidas_t;
    SIGNAL fim_sim : boolean := FALSE;

BEGIN

    clk <= NOT clk AFTER T_CLK / 2 WHEN NOT fim_sim ELSE
           clk;

    u_dut : ENTITY work.preditor_bc
        PORT MAP(
            clk => clk, reset => reset, start => start,
            done => done, residuo_valido => residuo_valido,
            fim_viz => fim_viz, fim_bloco => fim_bloco, ultimo_modo => ultimo_modo,
            zera_cont_viz => zera_cont_viz, inc_cont_viz => inc_cont_viz, sel_viz => sel_viz,
            zera_soma_dc => zera_soma_dc, ld_soma_dc => ld_soma_dc, ld_dc => ld_dc,
            zera_cont_pix => zera_cont_pix, inc_cont_pix => inc_cont_pix,
            zera_sad => zera_sad, ld_sad => ld_sad, set_min_max => set_min_max, ld_min => ld_min,
            zera_modo => zera_modo, inc_modo => inc_modo, sel_fase => sel_fase
        );

    saidas <= zera_cont_viz & inc_cont_viz & sel_viz & zera_soma_dc & ld_soma_dc & ld_dc &
              zera_cont_pix & inc_cont_pix & zera_sad & ld_sad & set_min_max & ld_min &
              zera_modo & inc_modo & sel_fase & residuo_valido & done;

    p_teste : PROCESS

        CONSTANT MAX_MSG : integer := 25; -- maximo de mensagens de falha impressas
        VARIABLE erros : integer := 0;
        VARIABLE checks : integer := 0;
        VARIABLE esperado_atual : saidas_t := S_IDLE;

        PROCEDURE falha(msg : string) IS
        BEGIN
            erros := erros + 1;
            IF erros <= MAX_MSG THEN
                REPORT "FALHA: " & msg SEVERITY error;
            ELSIF erros = MAX_MSG + 1 THEN
                REPORT "... demais falhas omitidas (so o total sera mostrado no final)" SEVERITY error;
            END IF;
        END PROCEDURE;

        FUNCTION img(v : saidas_t) RETURN string IS
            VARIABLE s : string(1 TO 17);
        BEGIN
            FOR i IN 0 TO 16 LOOP
                s(i + 1) := std_logic'image(v(16 - i))(2);
            END LOOP;
            RETURN s;
        END FUNCTION;

        PROCEDURE confere(esp : saidas_t; nome : string) IS
        BEGIN
            checks := checks + 1;
            IF saidas /= esp THEN
                falha(nome & ": saidas=" & img(saidas) & " esperado=" & img(esp));
            END IF;
            esperado_atual := esp;
        END PROCEDURE;

        -- Aplica as entradas, confere a propriedade Moore (saidas nao mudam com
        -- as entradas), espera a borda de subida e confere as saidas do novo estado.
        PROCEDURE passo(s, fv, fb, um : std_logic; esp : saidas_t; nome : string) IS
        BEGIN
            start <= s;
            fim_viz <= fv;
            fim_bloco <= fb;
            ultimo_modo <= um;
            WAIT FOR 2 ns;
            checks := checks + 1;
            IF saidas /= esperado_atual THEN
                falha(nome & ": saidas mudaram com as entradas (nao e Moore): " & img(saidas));
            END IF;
            WAIT UNTIL rising_edge(clk);
            WAIT FOR 1 ns;
            confere(esp, nome);
        END PROCEDURE;

        PROCEDURE aplica_reset(nome : string) IS
        BEGIN
            WAIT FOR 3 ns; -- meio do ciclo, longe da borda de subida
            reset <= '1';
            WAIT FOR 1 ns; -- sem esperar clock
            confere(S_IDLE, nome & " (reset assincrono)");
            WAIT UNTIL rising_edge(clk);
            WAIT FOR 1 ns;
            confere(S_IDLE, nome & " (reset mantido)");
            reset <= '0';
            start <= '0';
            fim_viz <= '0';
            fim_bloco <= '0';
            ultimo_modo <= '0';
        END PROCEDURE;

        TYPE caminho_t IS ARRAY (0 TO 9) OF saidas_t;
        -- Caminho curto (status todos em '1'): IDLE INIT SOMA_DC CALC_DC INIT_MODO
        -- CALC_SAD COMPARA INIT_RES GERA_RES FIM
        CONSTANT CAMINHO : caminho_t := (S_IDLE, S_INIT, S_SOMA_DC, S_CALC_DC, S_INIT_MODO,
                                        S_CALC_SAD, S_COMPARA, S_INIT_RES, S_GERA_RES, S_FIM);

    BEGIN
        ---------------------------
        -- 1) Reset inicial
        ---------------------------
        reset <= '1';
        WAIT FOR 12 ns;
        confere(S_IDLE, "apos reset inicial");
        WAIT UNTIL rising_edge(clk);
        WAIT FOR 1 ns;
        reset <= '0';
        confere(S_IDLE, "reset liberado, sem start");

        ---------------------------
        -- 2) IDLE: laco com start=0 e status irrelevantes
        ---------------------------
        passo('0', '0', '0', '0', S_IDLE, "IDLE start=0 (1)");
        passo('0', '1', '1', '1', S_IDLE, "IDLE start=0, status=1 ignorados");
        passo('0', '0', '0', '0', S_IDLE, "IDLE start=0 (3)");

        ---------------------------
        -- 3) Caminho completo
        ---------------------------
        passo('1', '0', '0', '0', S_INIT, "IDLE -> INIT (start=1)");
        passo('1', '0', '0', '0', S_SOMA_DC, "INIT -> SOMA_DC (start=1 ignorado)");
        passo('0', '0', '1', '1', S_SOMA_DC, "SOMA_DC laco (fim_viz=0; fim_bloco/ultimo_modo ignorados)");
        passo('0', '0', '0', '0', S_SOMA_DC, "SOMA_DC laco");
        passo('0', '0', '0', '0', S_SOMA_DC, "SOMA_DC laco");
        passo('0', '1', '0', '0', S_CALC_DC, "SOMA_DC -> CALC_DC (fim_viz=1)");
        passo('0', '1', '1', '1', S_INIT_MODO, "CALC_DC -> INIT_MODO (sempre)");
        passo('0', '0', '0', '0', S_CALC_SAD, "INIT_MODO -> CALC_SAD (sempre)");
        passo('0', '1', '0', '1', S_CALC_SAD, "CALC_SAD laco (fim_bloco=0; fim_viz/ultimo_modo ignorados)");
        passo('0', '0', '0', '0', S_CALC_SAD, "CALC_SAD laco");
        passo('0', '0', '1', '0', S_COMPARA, "CALC_SAD -> COMPARA (fim_bloco=1)");
        passo('0', '1', '1', '0', S_PROX_MODO, "COMPARA -> PROX_MODO (ultimo_modo=0)");
        passo('0', '0', '0', '0', S_INIT_MODO, "PROX_MODO -> INIT_MODO (sempre)");
        passo('0', '0', '0', '0', S_CALC_SAD, "INIT_MODO -> CALC_SAD (2o modo)");
        passo('0', '0', '1', '0', S_COMPARA, "CALC_SAD -> COMPARA (2o modo)");
        passo('0', '0', '0', '0', S_PROX_MODO, "COMPARA -> PROX_MODO (2o modo)");
        passo('0', '0', '0', '0', S_INIT_MODO, "PROX_MODO -> INIT_MODO");
        passo('0', '0', '0', '0', S_CALC_SAD, "INIT_MODO -> CALC_SAD (3o modo)");
        passo('0', '0', '1', '0', S_COMPARA, "CALC_SAD -> COMPARA (3o modo)");
        passo('0', '0', '0', '0', S_PROX_MODO, "COMPARA -> PROX_MODO (3o modo)");
        passo('0', '0', '0', '0', S_INIT_MODO, "PROX_MODO -> INIT_MODO");
        passo('0', '0', '0', '0', S_CALC_SAD, "INIT_MODO -> CALC_SAD (4o modo)");
        passo('0', '0', '1', '1', S_COMPARA, "CALC_SAD -> COMPARA (4o modo)");
        passo('0', '0', '0', '1', S_INIT_RES, "COMPARA -> INIT_RES (ultimo_modo=1)");
        passo('0', '1', '0', '1', S_GERA_RES, "INIT_RES -> GERA_RES (sempre)");
        passo('0', '1', '0', '1', S_GERA_RES, "GERA_RES laco (fim_bloco=0)");
        passo('0', '0', '0', '0', S_GERA_RES, "GERA_RES laco");
        passo('0', '0', '1', '0', S_FIM, "GERA_RES -> FIM (fim_bloco=1)");
        passo('1', '1', '1', '1', S_IDLE, "FIM -> IDLE (sempre)");
        passo('0', '0', '0', '0', S_IDLE, "IDLE apos o bloco");

        ---------------------------
        -- 4) Segundo bloco logo em seguida, so com 'start' de 1 ciclo
        ---------------------------
        passo('1', '0', '0', '0', S_INIT, "2o bloco: IDLE -> INIT");
        start <= '0';
        passo('0', '1', '1', '1', S_SOMA_DC, "2o bloco: INIT -> SOMA_DC");
        passo('0', '1', '1', '1', S_CALC_DC, "2o bloco: SOMA_DC -> CALC_DC");
        aplica_reset("reset em CALC_DC");

        ---------------------------
        -- 5) Reset assincrono a partir de cada estado do caminho curto
        ---------------------------
        FOR n IN 1 TO 9 LOOP
            passo('1', '1', '1', '1', S_INIT, "reset-por-estado: IDLE -> INIT");
            FOR i IN 2 TO n LOOP
                passo('1', '1', '1', '1', CAMINHO(i), "reset-por-estado: avanco");
            END LOOP;
            aplica_reset("reset em " & integer'image(n) & "o estado do caminho");
        END LOOP;

        -- PROX_MODO (fora do caminho curto)
        passo('1', '1', '1', '0', S_INIT, "PROX_MODO: IDLE -> INIT");
        passo('0', '1', '1', '0', S_SOMA_DC, "PROX_MODO: -> SOMA_DC");
        passo('0', '1', '1', '0', S_CALC_DC, "PROX_MODO: -> CALC_DC");
        passo('0', '1', '1', '0', S_INIT_MODO, "PROX_MODO: -> INIT_MODO");
        passo('0', '1', '1', '0', S_CALC_SAD, "PROX_MODO: -> CALC_SAD");
        passo('0', '1', '1', '0', S_COMPARA, "PROX_MODO: -> COMPARA");
        passo('0', '1', '1', '0', S_PROX_MODO, "PROX_MODO: -> PROX_MODO");
        aplica_reset("reset em PROX_MODO");

        -- Depois de qualquer reset a FSM tem que aceitar um novo start normalmente
        passo('1', '0', '0', '0', S_INIT, "start apos reset");
        passo('0', '0', '0', '0', S_SOMA_DC, "INIT -> SOMA_DC apos reset");

        ---------------------------
        -- Resumo
        ---------------------------
        REPORT integer'image(checks) & " verificacoes executadas." SEVERITY note;
        IF erros = 0 THEN
            REPORT "tb_preditor_bc: TODOS OS TESTES PASSARAM" SEVERITY note;
        ELSE
            REPORT "tb_preditor_bc: " & integer'image(erros) & " FALHA(S)" SEVERITY failure;
        END IF;
        fim_sim <= TRUE;
        WAIT;
    END PROCESS p_teste;

END ARCHITECTURE sim;