LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

---------------------------
-- BC (Bloco de Controle) = FSM do preditor.
-- Feito de acordo com o diagrama BO/BC (retangulo vermelho) e com o
-- diagrama de estados/tabela de saida da FSM.
--
-- Organizacao: FSM de 3 processos, tipo MOORE (saidas dependem so do estado):
--   1) registrador de estado (clock + reset assincrono)
--   2) logica de proximo estado (combinacional)
--   3) logica de saida (combinacional)
---------------------------
ENTITY preditor_bc IS
    PORT (
        ---------------------------
        -- Interface externa (vem/vai para o toplevel)
        ---------------------------
        clk : IN std_logic;
        reset : IN std_logic; -- assincrono, ativo em '1'; leva a FSM para IDLE
        start : IN std_logic; -- inicia o processamento de um bloco
        done : OUT std_logic; -- fim de todo o processamento do bloco
        residuo_valido : OUT std_logic; -- indica que 'residuo' do BO esta valido

        ---------------------------
        -- Status vindos do BO (BO -> BC)
        ---------------------------
        fim_viz : IN std_logic; -- contador de vizinhos chegou ao fim
        fim_bloco : IN std_logic; -- contador de pixels chegou ao fim (bloco 16x16 completo)
        ultimo_modo : IN std_logic; -- contador de modo esta no ultimo modo

        ---------------------------
        -- Controles enviados ao BO (BC -> BO)
        ---------------------------
        -- Contador de vizinhos
        zera_cont_viz : OUT std_logic; -- zera o contador de vizinhos
        inc_cont_viz : OUT std_logic; -- incrementa o contador de vizinhos
        sel_viz : OUT std_logic; -- '1' na fase de soma do DC (enderecos dos vizinhos seguem o contador de vizinhos)

        -- Calculo do DC (media dos vizinhos)
        zera_soma_dc : OUT std_logic; -- zera o acumulador da soma dos vizinhos
        ld_soma_dc : OUT std_logic; -- acumula topo + esquerda no registrador da soma
        ld_dc : OUT std_logic; -- guarda dc = (soma_dc + 16) >> 5

        -- Contador de pixels do bloco
        zera_cont_pix : OUT std_logic; -- zera o contador de pixels
        inc_cont_pix : OUT std_logic; -- incrementa o contador de pixels

        -- SAD e escolha do melhor modo
        zera_sad : OUT std_logic; -- zera o acumulador de SAD
        ld_sad : OUT std_logic; -- acumula |residuo| de um pixel no SAD
        set_min_max : OUT std_logic; -- inicializa sad_min com o maior valor possivel
        ld_min : OUT std_logic; -- se sad < sad_min, guarda SAD e modo (comparacao feita no BO)

        -- Contador de modo de predicao
        zera_modo : OUT std_logic; -- zera o contador de modo
        inc_modo : OUT std_logic; -- passa para o proximo modo
        sel_fase : OUT std_logic -- '0' = busca do melhor modo; '1' = geracao do residuo (usa o modo escolhido)
    );
END preditor_bc;

ARCHITECTURE rtl OF preditor_bc IS
    ---------------------------
    -- Estados da FSM (mesmos nomes do diagrama de estados)
    ---------------------------
    TYPE estado_t IS (
        IDLE, -- espera start
        INIT, -- prepara contadores e acumuladores
        SOMA_DC, -- soma um vizinho do topo e um da esquerda por ciclo (16 ciclos)
        CALC_DC, -- dc <= (soma_dc + 16) >> 5
        INIT_MODO, -- prepara a varredura de um modo
        CALC_SAD, -- acumula o SAD de um pixel por ciclo (256 ciclos)
        COMPARA, -- guarda SAD e modo se sad < sad_min
        PROX_MODO, -- passa para o proximo modo
        INIT_RES, -- prepara a varredura final (residuos)
        GERA_RES, -- envia um residuo por ciclo (256 ciclos)
        FIM -- sinaliza o fim do bloco
    );

    SIGNAL estado_atual : estado_t; -- saida do registrador de estado
    SIGNAL proximo_estado : estado_t; -- entrada do registrador de estado

BEGIN
    ---------------------------
    -- registrador de estado
    -- Reset assincrono leva ao IDLE; a cada
    -- borda de subida do clock o estado atual recebe o proximo estado.
    ---------------------------

    p_registrador_estado : PROCESS (clk, reset)
    BEGIN
        IF reset = '1' THEN
            estado_atual <= IDLE;
        ELSIF rising_edge(clk) THEN
            estado_atual <= proximo_estado;
        END IF;
    END PROCESS p_registrador_estado;

    ---------------------------
    -- logica de proximo estado
    -- Decide, a partir do estado atual e dos status/entradas, para onde ir.
    ---------------------------
    p_proximo_estado : PROCESS (ALL)
    BEGIN
        proximo_estado <= estado_atual; -- padrao: fica onde esta

        CASE estado_atual IS

            WHEN IDLE =>
                IF start = '1' THEN
                    proximo_estado <= INIT;
                END IF;

            WHEN INIT =>
                proximo_estado <= SOMA_DC;

            WHEN SOMA_DC =>
                IF fim_viz = '1' THEN -- ultimo par de vizinhos sendo somado neste ciclo
                    proximo_estado <= CALC_DC;
                END IF;

            WHEN CALC_DC =>
                proximo_estado <= INIT_MODO;

            WHEN INIT_MODO =>
                proximo_estado <= CALC_SAD;

            WHEN CALC_SAD =>
                IF fim_bloco = '1' THEN -- ultimo pixel sendo acumulado neste ciclo
                    proximo_estado <= COMPARA;
                END IF;

            WHEN COMPARA =>
                IF ultimo_modo = '1' THEN -- todos os modos avaliados
                    proximo_estado <= INIT_RES;
                ELSE
                    proximo_estado <= PROX_MODO;
                END IF;

            WHEN PROX_MODO =>
                proximo_estado <= INIT_MODO;

            WHEN INIT_RES =>
                proximo_estado <= GERA_RES;

            WHEN GERA_RES =>
                IF fim_bloco = '1' THEN -- ultimo residuo sendo enviado neste ciclo
                    proximo_estado <= FIM;
                END IF;

            WHEN FIM =>
                proximo_estado <= IDLE;

            WHEN OTHERS =>
                proximo_estado <= IDLE; -- so por seguraça.

        END CASE;
    END PROCESS p_proximo_estado;

    ---------------------------
    -- logica de saida
    -- Todas as saidas comecam em '0'; cada estado so liga ('1') os sinais que usa
    ---------------------------
    p_saidas : PROCESS (ALL)
    BEGIN
        -- Valores padrao: tudo desligado
        zera_cont_viz <= '0';
        inc_cont_viz <= '0';
        sel_viz <= '0';
        zera_soma_dc <= '0';
        ld_soma_dc <= '0';
        ld_dc <= '0';
        zera_cont_pix <= '0';
        inc_cont_pix <= '0';
        zera_sad <= '0';
        ld_sad <= '0';
        set_min_max <= '0';
        ld_min <= '0';
        zera_modo <= '0';
        inc_modo <= '0';
        sel_fase <= '0';
        residuo_valido <= '0';
        done <= '0';

        CASE estado_atual IS

            WHEN IDLE =>
                NULL; -- nenhum sinal ativo

            WHEN INIT => -- prepara contadores e acumuladores
                zera_cont_viz <= '1';
                zera_soma_dc <= '1';
                set_min_max <= '1';
                zera_modo <= '1';

            WHEN SOMA_DC => -- soma vizinhos topo + esquerda
                sel_viz <= '1';
                ld_soma_dc <= '1';
                inc_cont_viz <= '1';

            WHEN CALC_DC => -- calcula o DC
                ld_dc <= '1';

            WHEN INIT_MODO => -- prepara varredura de um modo
                zera_cont_pix <= '1';
                zera_sad <= '1';

            WHEN CALC_SAD => -- acumula SAD de um pixel por ciclo
                ld_sad <= '1';
                inc_cont_pix <= '1';

            WHEN COMPARA => -- atualiza o minimo se este modo for melhor
                ld_min <= '1';

            WHEN PROX_MODO => -- avanca o modo
                inc_modo <= '1';

            WHEN INIT_RES => -- prepara varredura final
                zera_cont_pix <= '1';
                sel_fase <= '1';

            WHEN GERA_RES => -- envia um residuo por ciclo
                residuo_valido <= '1';
                inc_cont_pix <= '1';
                sel_fase <= '1';

            WHEN FIM => -- sinaliza fim do bloco
                done <= '1';

            WHEN OTHERS =>
                NULL;

        END CASE;
    END PROCESS p_saidas;
END ARCHITECTURE rtl;