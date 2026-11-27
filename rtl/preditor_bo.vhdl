LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

LIBRARY work;
USE work.types_pkg.ALL;
---------------------------
-- BO (Bloco Operativo) = caminho de dados do preditor intra 16x16.
-- Executa contagens, calculos de DC e Plano, predicao, calculo de residuo,
-- acumulacao de SAD e selecao do modo de menor SAD sob comando do BC.
---------------------------
ENTITY preditor_bo IS
    GENERIC (
        PIXEL_W : positive := PIXEL_W_PADRAO; -- largura em bits de cada pixel (padrao: 8)
        END_VIZ_W : positive := END_VIZ_W_PADRAO; -- largura do endereco dos vizinhos (padrao: 4)
        END_PIX_W : positive := END_PIX_W_PADRAO; -- largura do endereco do bloco 16x16 (padrao: 8)
        RESIDUO_W : positive := RESIDUO_W_PADRAO; -- largura do residuo com sinal (padrao: 9)
        SAD_W : positive := SAD_W_PADRAO; -- largura do acumulador/minimo de SAD (padrao: 16)
        MODO_W : positive := MODO_W_PADRAO -- largura do codigo do modo (padrao: 2)
    );
    PORT (
        clk : IN std_logic; -- clock sincrono para registradores e contadores do BO

        ---------------------------
        -- Dados vindos das memorias / canto (via toplevel)
        ---------------------------
        pixel_topo : IN std_logic_vector(PIXEL_W - 1 DOWNTO 0); -- amostra da linha superior (MEM_TOPO)
        pixel_esq : IN std_logic_vector(PIXEL_W - 1 DOWNTO 0); -- amostra da coluna esquerda (MEM_ESQ)
        pixel_orig : IN std_logic_vector(PIXEL_W - 1 DOWNTO 0); -- pixel original do bloco (MEM_ORIG)
        pixel_canto : IN std_logic_vector(PIXEL_W - 1 DOWNTO 0); -- pixel do canto superior esquerdo

        ---------------------------
        -- Sinais de controle vindos do BC (BC -> BO)
        ---------------------------
        zera_cont_viz : IN std_logic; -- zera contador de vizinhos
        inc_cont_viz : IN std_logic; -- incrementa contador de vizinhos
        sel_viz : IN std_logic; -- '1' endereca vizinhos via cont_viz; '0' usa (x, y) do bloco
        zera_soma_dc : IN std_logic; -- zera acumuladores da fase de vizinhos (soma_dc, H, V)
        ld_soma_dc : IN std_logic; -- habilita acumulacao da soma dos vizinhos e parametro 'a'
        ld_dc : IN std_logic; -- carrega valores calculados de DC, b e c
        zera_cont_pix : IN std_logic; -- zera contador de pixels do bloco
        inc_cont_pix : IN std_logic; -- incrementa contador de pixels do bloco
        zera_sad : IN std_logic; -- zera acumulador de SAD do modo atual
        ld_sad : IN std_logic; -- acumula |residuo| do pixel atual no SAD
        set_min_max : IN std_logic; -- inicializa sad_min com o maior valor possivel ('1's)
        ld_min : IN std_logic; -- atualiza sad_min e modo_escolhido se sad < sad_min
        zera_modo : IN std_logic; -- zera contador de modo de predicao
        inc_modo : IN std_logic; -- avanca para o proximo modo de predicao
        sel_fase : IN std_logic; -- '0' = modo em avaliacao (busca); '1' = modo escolhido (residuo)

        ---------------------------
        -- Sinais de status enviados ao BC (BO -> BC)
        ---------------------------
        fim_viz : OUT std_logic; -- '1' quando contador de vizinhos atinge o valor maximo (15)
        fim_bloco : OUT std_logic; -- '1' quando contador de pixels atinge o valor maximo (255)
        ultimo_modo : OUT std_logic; -- '1' quando contador de modo atinge o ultimo modo (3)

        ---------------------------
        -- Saidas para o exterior (via toplevel)
        ---------------------------
        end_pixel : OUT std_logic_vector(END_PIX_W - 1 DOWNTO 0); -- endereco enviado a MEM_ORIG
        end_topo : OUT std_logic_vector(END_VIZ_W - 1 DOWNTO 0); -- endereco enviado a MEM_TOPO
        end_esq : OUT std_logic_vector(END_VIZ_W - 1 DOWNTO 0); -- endereco enviado a MEM_ESQ
        residuo : OUT std_logic_vector(RESIDUO_W - 1 DOWNTO 0); -- diferenca com sinal: orig - predito
        modo_escolhido : OUT std_logic_vector(MODO_W - 1 DOWNTO 0); -- codigo do modo com menor SAD
        sad_min : OUT std_logic_vector(SAD_W - 1 DOWNTO 0) -- menor SAD obtido entre os modos
    );
END preditor_bo;

ARCHITECTURE rtl OF preditor_bo IS

    -- Sinais internos do contador de pixels (0 a 255) e coordenadas (x, y) no bloco 16x16
    SIGNAL sreg_pix : UNSIGNED(END_PIX_W - 1 DOWNTO 0);
    SIGNAL ssum_pix : UNSIGNED(END_PIX_W DOWNTO 0);
    SIGNAL smux_pix : std_logic_vector(END_PIX_W - 1 DOWNTO 0);
    SIGNAL sen_pix : std_logic;
    SIGNAL s_x : UNSIGNED(3 DOWNTO 0); -- coluna x = bits [3:0] do indice do pixel
    SIGNAL s_y : UNSIGNED(3 DOWNTO 0); -- linha y = bits [7:4] do indice do pixel

    -- Sinais internos do contador de vizinhos (0 a 15)
    SIGNAL sreg_viz : UNSIGNED(END_VIZ_W - 1 DOWNTO 0);
    SIGNAL ssum_viz : UNSIGNED(END_VIZ_W DOWNTO 0);
    SIGNAL smux_viz : std_logic_vector(END_VIZ_W - 1 DOWNTO 0);
    SIGNAL sen_viz : std_logic;

    -- Sinais internos do contador de modo (0 a 3: Vertical, Horizontal, DC, Plano)
    SIGNAL sreg_modo : UNSIGNED(MODO_W - 1 DOWNTO 0);
    SIGNAL ssum_modo : UNSIGNED(MODO_W DOWNTO 0);
    SIGNAL smux_modo : std_logic_vector(MODO_W - 1 DOWNTO 0);
    SIGNAL sen_modo : std_logic;

    -- Enderecos selecionados para as memorias de vizinhos
    SIGNAL smux_end_topo : std_logic_vector(END_VIZ_W - 1 DOWNTO 0);
    SIGNAL smux_end_esq : std_logic_vector(END_VIZ_W - 1 DOWNTO 0);

    -- Sinais para acumulacao da soma dos vizinhos, parametro 'a' e predicao DC
    SIGNAL s_topo_u : UNSIGNED(PIXEL_W - 1 DOWNTO 0);
    SIGNAL s_esq_u : UNSIGNED(PIXEL_W - 1 DOWNTO 0);
    SIGNAL ssum_1 : UNSIGNED(PIXEL_W DOWNTO 0);
    SIGNAL s_sum1_13 : UNSIGNED(12 DOWNTO 0);
    SIGNAL ssum_dc : UNSIGNED(13 DOWNTO 0);
    SIGNAL smux_soma : std_logic_vector(12 DOWNTO 0);
    SIGNAL sreg_soma : UNSIGNED(12 DOWNTO 0);
    SIGNAL sen_soma : std_logic;
    SIGNAL s_a_novo : UNSIGNED(12 DOWNTO 0);
    SIGNAL sreg_a : UNSIGNED(12 DOWNTO 0);
    SIGNAL s_soma16 : UNSIGNED(12 DOWNTO 0);
    SIGNAL s_dc_novo : UNSIGNED(PIXEL_W - 1 DOWNTO 0);
    SIGNAL sreg_dc : UNSIGNED(PIXEL_W - 1 DOWNTO 0);

    -- Sinais para calculo dos gradientes/pesos H e V e ajuste pelo pixel de canto
    SIGNAL s_peso : SIGNED(4 DOWNTO 0);
    SIGNAL s_topo_s : SIGNED(PIXEL_W DOWNTO 0);
    SIGNAL s_esq_s : SIGNED(PIXEL_W DOWNTO 0);
    SIGNAL s_mult_h : SIGNED(12 DOWNTO 0);
    SIGNAL s_mult_v : SIGNED(12 DOWNTO 0);
    SIGNAL s_mult_h16 : UNSIGNED(15 DOWNTO 0);
    SIGNAL s_mult_v16 : UNSIGNED(15 DOWNTO 0);
    SIGNAL ssum_h : UNSIGNED(16 DOWNTO 0);
    SIGNAL ssum_v : UNSIGNED(16 DOWNTO 0);
    SIGNAL smux_h : std_logic_vector(15 DOWNTO 0);
    SIGNAL smux_v : std_logic_vector(15 DOWNTO 0);
    SIGNAL sreg_h_u : UNSIGNED(15 DOWNTO 0);
    SIGNAL sreg_v_u : UNSIGNED(15 DOWNTO 0);
    SIGNAL s_h_acc : SIGNED(15 DOWNTO 0);
    SIGNAL s_v_acc : SIGNED(15 DOWNTO 0);
    SIGNAL s_canto_8 : SIGNED(PIXEL_W + 3 DOWNTO 0);
    SIGNAL s_h_lin : SIGNED(16 DOWNTO 0);
    SIGNAL s_v_lin : SIGNED(16 DOWNTO 0);

    -- Sinais para calculo dos parametros angulares/lineares b e c do modo Plano
    SIGNAL s_h5 : SIGNED(19 DOWNTO 0);
    SIGNAL s_h5_32 : SIGNED(19 DOWNTO 0);
    SIGNAL s_b_desl : SIGNED(19 DOWNTO 0);
    SIGNAL s_b_novo : SIGNED(11 DOWNTO 0);
    SIGNAL s_v5 : SIGNED(19 DOWNTO 0);
    SIGNAL s_v5_32 : SIGNED(19 DOWNTO 0);
    SIGNAL s_c_desl : SIGNED(19 DOWNTO 0);
    SIGNAL s_c_novo : SIGNED(11 DOWNTO 0);
    SIGNAL sreg_b : SIGNED(11 DOWNTO 0);
    SIGNAL sreg_c : SIGNED(11 DOWNTO 0);

    -- Sinais para avaliacao e saturacao (clipping) da predicao do modo Plano
    SIGNAL s_a_s : SIGNED(13 DOWNTO 0);
    SIGNAL s_a_mais16 : SIGNED(13 DOWNTO 0);
    SIGNAL s_x_menos7 : SIGNED(4 DOWNTO 0);
    SIGNAL s_y_menos7 : SIGNED(4 DOWNTO 0);
    SIGNAL s_termo_b : SIGNED(16 DOWNTO 0);
    SIGNAL s_termo_c : SIGNED(16 DOWNTO 0);
    SIGNAL s_a16_17 : UNSIGNED(16 DOWNTO 0);
    SIGNAL s_termo_b_u : UNSIGNED(16 DOWNTO 0);
    SIGNAL s_termo_c_u : UNSIGNED(16 DOWNTO 0);
    SIGNAL ssum_p2 : UNSIGNED(17 DOWNTO 0);
    SIGNAL s_p2 : UNSIGNED(16 DOWNTO 0);
    SIGNAL ssum_p3 : UNSIGNED(17 DOWNTO 0);
    SIGNAL s_soma_plano : SIGNED(16 DOWNTO 0);
    SIGNAL s_plano_sh : SIGNED(11 DOWNTO 0);
    SIGNAL s_pred_plano : UNSIGNED(PIXEL_W - 1 DOWNTO 0);

    -- Sinais de selecao de modo, pixel predito, residuo e acumulacao de SAD
    SIGNAL smux_modo_ativo : std_logic_vector(MODO_W - 1 DOWNTO 0);
    SIGNAL s_pred : std_logic_vector(PIXEL_W - 1 DOWNTO 0);
    SIGNAL s_orig_s : SIGNED(PIXEL_W DOWNTO 0);
    SIGNAL s_pred_s : SIGNED(PIXEL_W DOWNTO 0);
    SIGNAL s_dif : SIGNED(RESIDUO_W - 1 DOWNTO 0);
    SIGNAL s_abs : SIGNED(RESIDUO_W - 1 DOWNTO 0);
    SIGNAL s_abs_dif : UNSIGNED(PIXEL_W - 1 DOWNTO 0);
    SIGNAL s_abs_dif_sad : UNSIGNED(SAD_W - 1 DOWNTO 0);
    SIGNAL ssum_sad : UNSIGNED(SAD_W DOWNTO 0);
    SIGNAL smux_sad : std_logic_vector(SAD_W - 1 DOWNTO 0);
    SIGNAL sreg_sad : UNSIGNED(SAD_W - 1 DOWNTO 0);
    SIGNAL sen_sad : std_logic;

    -- Sinais de comparacao e registro do menor SAD e melhor modo
    SIGNAL s_menor : std_logic;
    SIGNAL s_en_min : std_logic;
    SIGNAL sen_sad_min : std_logic;
    SIGNAL smux_min : std_logic_vector(SAD_W - 1 DOWNTO 0);
    SIGNAL sreg_sad_min : UNSIGNED(SAD_W - 1 DOWNTO 0);
    SIGNAL sreg_modo_min : UNSIGNED(MODO_W - 1 DOWNTO 0);

BEGIN

    --------------------------------------------------
    -- CONTADORES (pixel, vizinho e modo)
    --------------------------------------------------

    -- Contador de pixels do bloco 16x16 (0..255)
    Soma_pix : ENTITY work.unsigned_adder(arch)
        GENERIC MAP(N => END_PIX_W)
        PORT MAP(input_a => sreg_pix, input_b => to_unsigned(1, END_PIX_W), sum => ssum_pix);

    Mux_pix : ENTITY work.mux_2to1(behavior)
        GENERIC MAP(N => END_PIX_W)
        PORT MAP(
            sel => zera_cont_pix, in_0 => std_logic_vector(ssum_pix(END_PIX_W - 1 DOWNTO 0)),
            in_1 => (OTHERS => '0'), y => smux_pix);

    Reg_pix : ENTITY work.unsigned_register(behavior)
        GENERIC MAP(N => END_PIX_W)
        PORT MAP(clk => clk, enable => sen_pix, d => UNSIGNED(smux_pix), q => sreg_pix);

    sen_pix <= zera_cont_pix OR inc_cont_pix;

    -- Contador de vizinhos de borda (0..15)
    Soma_viz : ENTITY work.unsigned_adder(arch)
        GENERIC MAP(N => END_VIZ_W)
        PORT MAP(input_a => sreg_viz, input_b => to_unsigned(1, END_VIZ_W), sum => ssum_viz);

    Mux_viz : ENTITY work.mux_2to1(behavior)
        GENERIC MAP(N => END_VIZ_W)
        PORT MAP(
            sel => zera_cont_viz, in_0 => std_logic_vector(ssum_viz(END_VIZ_W - 1 DOWNTO 0)),
            in_1 => (OTHERS => '0'), y => smux_viz);

    Reg_viz : ENTITY work.unsigned_register(behavior)
        GENERIC MAP(N => END_VIZ_W)
        PORT MAP(clk => clk, enable => sen_viz, d => UNSIGNED(smux_viz), q => sreg_viz);

    sen_viz <= zera_cont_viz OR inc_cont_viz;

    -- Contador de modo de predicao (0..3)
    Soma_modo : ENTITY work.unsigned_adder(arch)
        GENERIC MAP(N => MODO_W)
        PORT MAP(input_a => sreg_modo, input_b => to_unsigned(1, MODO_W), sum => ssum_modo);

    Mux_modo : ENTITY work.mux_2to1(behavior)
        GENERIC MAP(N => MODO_W)
        PORT MAP(
            sel => zera_modo, in_0 => std_logic_vector(ssum_modo(MODO_W - 1 DOWNTO 0)),
            in_1 => (OTHERS => '0'), y => smux_modo);

    Reg_modo : ENTITY work.unsigned_register(behavior)
        GENERIC MAP(N => MODO_W)
        PORT MAP(clk => clk, enable => sen_modo, d => UNSIGNED(smux_modo), q => sreg_modo);

    sen_modo <= zera_modo OR inc_modo;

    -- Sinais de fim de contagem enviados para a FSM (BC)
    fim_bloco <= '1' WHEN sreg_pix = (2 ** END_PIX_W - 1) ELSE
                 '0';
    fim_viz <= '1' WHEN sreg_viz = (2 ** END_VIZ_W - 1) ELSE
               '0';
    ultimo_modo <= '1' WHEN sreg_modo = (2 ** MODO_W - 1) ELSE
                   '0';

    -- Decompoe o indice linear do pixel (0..255) em coordenadas (x, y) de 0..15
    s_x <= sreg_pix(3 DOWNTO 0);
    s_y <= sreg_pix(7 DOWNTO 4);

    --------------------------------------------------
    -- ENDERECAMENTO DAS MEMORIAS
    --------------------------------------------------
    -- Quando sel_viz = '1' (fase SOMA_DC), ambos os enderecos seguem sreg_viz;
    -- quando sel_viz = '0' (varredura do bloco), end_esq usa y e end_topo usa x.
    Mux_Esq : ENTITY work.mux_2to1(behavior)
        GENERIC MAP(N => END_VIZ_W)
        PORT MAP(
            sel => sel_viz, in_0 => std_logic_vector(s_y), in_1 => std_logic_vector(sreg_viz),
            y => smux_end_esq);

    Mux_Topo : ENTITY work.mux_2to1(behavior)
        GENERIC MAP(N => END_VIZ_W)
        PORT MAP(
            sel => sel_viz, in_0 => std_logic_vector(s_x), in_1 => std_logic_vector(sreg_viz),
            y => smux_end_topo);

    end_pixel <= std_logic_vector(sreg_pix);
    end_topo <= smux_end_topo;
    end_esq <= smux_end_esq;

    --------------------------------------------------
    -- ACUMULACAO DOS VIZINHOS, PARAMETRO 'a' E DC
    --------------------------------------------------
    s_topo_u <= UNSIGNED(pixel_topo);
    s_esq_u <= UNSIGNED(pixel_esq);

    -- Soma par atual de vizinhos (topo + esq)
    Add_1 : ENTITY work.unsigned_adder(arch)
        GENERIC MAP(N => PIXEL_W)
        PORT MAP(input_a => s_topo_u, input_b => s_esq_u, sum => ssum_1);

    s_sum1_13 <= resize(ssum_1, 13);

    -- Acumula soma dos vizinhos ao longo dos 16 ciclos
    Add_2 : ENTITY work.unsigned_adder(arch)
        GENERIC MAP(N => 13)
        PORT MAP(input_a => s_sum1_13, input_b => sreg_soma, sum => ssum_dc);

    Mux_Soma : ENTITY work.mux_2to1(behavior)
        GENERIC MAP(N => 13)
        PORT MAP(
            sel => zera_soma_dc, in_0 => std_logic_vector(ssum_dc(12 DOWNTO 0)),
            in_1 => (OTHERS => '0'), y => smux_soma);

    sen_soma <= zera_soma_dc OR ld_soma_dc;

    Reg_Soma_DC : ENTITY work.unsigned_register(behavior)
        GENERIC MAP(N => 13)
        PORT MAP(clk => clk, enable => sen_soma, d => UNSIGNED(smux_soma), q => sreg_soma);

    -- Atualiza parametro 'a' com deslocamento a esquerda de 4 bits (x16)
    s_a_novo <= s_sum1_13(8 DOWNTO 0) & "0000";

    Reg_A : ENTITY work.unsigned_register(behavior)
        GENERIC MAP(N => 13)
        PORT MAP(clk => clk, enable => ld_soma_dc, d => s_a_novo, q => sreg_a);

    -- Calcula DC arredondado: (soma_dc + 16) >> 5
    s_soma16 <= sreg_soma + 16;
    s_dc_novo <= s_soma16(12 DOWNTO 5);

    Reg_DC : ENTITY work.unsigned_register(behavior)
        GENERIC MAP(N => PIXEL_W)
        PORT MAP(clk => clk, enable => ld_dc, d => s_dc_novo, q => sreg_dc);

    --------------------------------------------------
    -- ACUMULACAO DE H E V (PESOS (j - 7) E CANTO)
    --------------------------------------------------
    s_peso <= resize(SIGNED('0' & sreg_viz), 5) - 7;
    s_topo_s <= SIGNED('0' & s_topo_u);
    s_esq_s <= SIGNED('0' & s_esq_u);

    s_mult_h <= resize(s_peso * s_topo_s, 13);
    s_mult_v <= resize(s_peso * s_esq_s, 13);

    s_mult_h16 <= UNSIGNED(resize(s_mult_h, 16));
    s_mult_v16 <= UNSIGNED(resize(s_mult_v, 16));

    -- Obs.: H e V sao grandezas COM SINAL (complemento de dois, 16 bits). O somador sem sinal
    -- serve porque a soma em complemento de dois e igual bit a bit e o resultado e truncado em 16 bits.
    Add_H : ENTITY work.unsigned_adder(arch)
        GENERIC MAP(N => 16)
        PORT MAP(input_a => s_mult_h16, input_b => sreg_h_u, sum => ssum_h);

    Add_V : ENTITY work.unsigned_adder(arch)
        GENERIC MAP(N => 16)
        PORT MAP(input_a => s_mult_v16, input_b => sreg_v_u, sum => ssum_v);

    Mux_H : ENTITY work.mux_2to1(behavior)
        GENERIC MAP(N => 16)
        PORT MAP(
            sel => zera_soma_dc, in_0 => std_logic_vector(ssum_h(15 DOWNTO 0)),
            in_1 => (OTHERS => '0'), y => smux_h);

    Mux_V : ENTITY work.mux_2to1(behavior)
        GENERIC MAP(N => 16)
        PORT MAP(
            sel => zera_soma_dc, in_0 => std_logic_vector(ssum_v(15 DOWNTO 0)),
            in_1 => (OTHERS => '0'), y => smux_v);

    Reg_H_U : ENTITY work.unsigned_register(behavior)
        GENERIC MAP(N => 16)
        PORT MAP(clk => clk, enable => sen_soma, d => UNSIGNED(smux_h), q => sreg_h_u);

    Reg_V_U : ENTITY work.unsigned_register(behavior)
        GENERIC MAP(N => 16)
        PORT MAP(clk => clk, enable => sen_soma, d => UNSIGNED(smux_v), q => sreg_v_u);

    s_h_acc <= SIGNED(sreg_h_u);
    s_v_acc <= SIGNED(sreg_v_u);

    -- Subtrai 8 * pixel_canto (deslocamento de 3 bits a esquerda)
    s_canto_8 <= SIGNED('0' & pixel_canto & "000");

    s_h_lin <= resize(s_h_acc, 17) - resize(s_canto_8, 17);
    s_v_lin <= resize(s_v_acc, 17) - resize(s_canto_8, 17);

    --------------------------------------------------
    -- CALCULO DOS PARAMETROS b E c DO MODO PLANO
    --------------------------------------------------
    -- Formula: ((5 * h_lin) + 32) >> 6 e o equivalente para v_lin
    s_h5 <= resize(s_h_lin * to_signed(5, 4), 20);
    s_h5_32 <= s_h5 + 32;
    s_b_desl <= shift_right(s_h5_32, 6);
    s_b_novo <= s_b_desl(11 DOWNTO 0);

    s_v5 <= resize(s_v_lin * to_signed(5, 4), 20);
    s_v5_32 <= s_v5 + 32;
    s_c_desl <= shift_right(s_v5_32, 6);
    s_c_novo <= s_c_desl(11 DOWNTO 0);

    Reg_B : ENTITY work.signed_register(behavior)
        GENERIC MAP(N => 12)
        PORT MAP(clk => clk, enable => ld_dc, d => s_b_novo, q => sreg_b);

    Reg_C : ENTITY work.signed_register(behavior)
        GENERIC MAP(N => 12)
        PORT MAP(clk => clk, enable => ld_dc, d => s_c_novo, q => sreg_c);

    --------------------------------------------------
    -- PREDICAO DO MODO PLANO E SATURACAO (CLIP)
    --------------------------------------------------
    s_a_s <= SIGNED('0' & sreg_a);
    s_a_mais16 <= s_a_s + 16;
    s_x_menos7 <= SIGNED('0' & s_x) - 7;
    s_y_menos7 <= SIGNED('0' & s_y) - 7;

    s_termo_b <= resize(sreg_b * s_x_menos7, 17);
    s_termo_c <= resize(sreg_c * s_y_menos7, 17);

    s_a16_17 <= UNSIGNED(resize(s_a_mais16, 17));
    s_termo_b_u <= UNSIGNED(s_termo_b);
    s_termo_c_u <= UNSIGNED(s_termo_c);

    Add_P2 : ENTITY work.unsigned_adder(arch)
        GENERIC MAP(N => 17)
        PORT MAP(input_a => s_a16_17, input_b => s_termo_b_u, sum => ssum_p2);

    s_p2 <= ssum_p2(16 DOWNTO 0);

    Add_P3 : ENTITY work.unsigned_adder(arch)
        GENERIC MAP(N => 17)
        PORT MAP(input_a => s_p2, input_b => s_termo_c_u, sum => ssum_p3);

    s_soma_plano <= SIGNED(ssum_p3(16 DOWNTO 0));
    s_plano_sh <= shift_right(s_soma_plano, 5)(11 DOWNTO 0);

    -- Satura o resultado na faixa valida de pixels [0 .. 2^PIXEL_W - 1]
    s_pred_plano <= (OTHERS => '0') WHEN s_plano_sh < 0 ELSE
                    (OTHERS => '1') WHEN s_plano_sh > to_signed(2 ** PIXEL_W - 1, 12) ELSE
                    UNSIGNED(s_plano_sh(PIXEL_W - 1 DOWNTO 0));

    --------------------------------------------------
    -- SELECAO DO MODO ATIVO E DO PIXEL PREDITO
    --------------------------------------------------
    -- sel_fase = '0' usa o modo em teste (sreg_modo); '1' usa o vencedor (sreg_modo_min)
    Mux_Modo_Ativo : ENTITY work.mux_2to1(behavior)
        GENERIC MAP(N => MODO_W)
        PORT MAP(
            sel => sel_fase, in_0 => std_logic_vector(sreg_modo),
            in_1 => std_logic_vector(sreg_modo_min), y => smux_modo_ativo);

    -- Modos: "00" = Vertical (topo), "01" = Horizontal (esq), "10" = DC, "11" = Plano
    WITH smux_modo_ativo SELECT
        s_pred <= pixel_topo WHEN "00",
        pixel_esq WHEN "01",
        std_logic_vector(sreg_dc) WHEN "10",
        std_logic_vector(s_pred_plano) WHEN OTHERS;

    --------------------------------------------------
    -- RESIDUO, VALOR ABSOLUTO E ACUMULADOR DE SAD
    --------------------------------------------------
    s_orig_s <= SIGNED('0' & pixel_orig);
    s_pred_s <= SIGNED('0' & s_pred);

    -- Residuo com sinal: pixel_orig - pixel_predito
    s_dif <= resize(s_orig_s, RESIDUO_W) - resize(s_pred_s, RESIDUO_W);

    -- Modulo do residuo acumulado no SAD do modo atual
    s_abs <= ABS(s_dif);
    s_abs_dif <= UNSIGNED(s_abs(PIXEL_W - 1 DOWNTO 0));
    s_abs_dif_sad <= resize(s_abs_dif, SAD_W);

    Add_SAD : ENTITY work.unsigned_adder(arch)
        GENERIC MAP(N => SAD_W)
        PORT MAP(input_a => s_abs_dif_sad, input_b => sreg_sad, sum => ssum_sad);

    Mux_SAD : ENTITY work.mux_2to1(behavior)
        GENERIC MAP(N => SAD_W)
        PORT MAP(
            sel => zera_sad, in_0 => std_logic_vector(ssum_sad(SAD_W - 1 DOWNTO 0)),
            in_1 => (OTHERS => '0'), y => smux_sad);

    sen_sad <= zera_sad OR ld_sad;

    Reg_SAD : ENTITY work.unsigned_register(behavior)
        GENERIC MAP(N => SAD_W)
        PORT MAP(clk => clk, enable => sen_sad, d => UNSIGNED(smux_sad), q => sreg_sad);

    residuo <= std_logic_vector(s_dif);

    --------------------------------------------------
    -- COMPARACAO E REGISTRO DO MENOR SAD E MELHOR MODO
    --------------------------------------------------
    -- Atualiza apenas se o SAD atual for estritamente menor que sad_min
    s_menor <= '1' WHEN sreg_sad < sreg_sad_min ELSE
               '0';
    s_en_min <= ld_min AND s_menor;
    sen_sad_min <= set_min_max OR s_en_min;

    -- set_min_max = '1' carrega todos os bits em '1' para iniciar a busca do minimo
    Mux_Min : ENTITY work.mux_2to1(behavior)
        GENERIC MAP(N => SAD_W)
        PORT MAP(
            sel => set_min_max, in_0 => std_logic_vector(sreg_sad),
            in_1 => (OTHERS => '1'), y => smux_min);

    Reg_SAD_Min : ENTITY work.unsigned_register(behavior)
        GENERIC MAP(N => SAD_W)
        PORT MAP(clk => clk, enable => sen_sad_min, d => UNSIGNED(smux_min), q => sreg_sad_min);

    Reg_Modo_Min : ENTITY work.unsigned_register(behavior)
        GENERIC MAP(N => MODO_W)
        PORT MAP(clk => clk, enable => s_en_min, d => sreg_modo, q => sreg_modo_min);

    sad_min <= std_logic_vector(sreg_sad_min);
    modo_escolhido <= std_logic_vector(sreg_modo_min);

END ARCHITECTURE rtl;