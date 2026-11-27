LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

LIBRARY work;
USE work.types_pkg.ALL;

---------------------------
-- Toplevel: Preditor intra 16x16.
-- Feito de acordo com o diagrama do toplevel.
-- As memorias (MEM_TOPO, MEM_ESQ, MEM_ORIG) ficam FORA deste modulo:
-- aqui so saem os enderecos e entram os pixels lidos.
-- Este modulo apenas conecta o BC (controle) ao BO (operativo).
---------------------------
ENTITY preditor_intra IS
    GENERIC (
        PIXEL_W : positive := PIXEL_W_PADRAO; -- bits de cada pixel
        END_VIZ_W : positive := END_VIZ_W_PADRAO; -- bits do endereco dos vizinhos
        END_PIX_W : positive := END_PIX_W_PADRAO; -- bits do endereco do pixel original
        RESIDUO_W : positive := RESIDUO_W_PADRAO; -- bits do residuo (com sinal)
        SAD_W : positive := SAD_W_PADRAO; -- bits do SAD
        MODO_W : positive := MODO_W_PADRAO -- bits do numero do modo
    );
    PORT (
        -- Controle global
        clk : IN std_logic;
        reset : IN std_logic;
        start : IN std_logic;

        -- Dados vindos das memorias
        pixel_topo : IN std_logic_vector(PIXEL_W - 1 DOWNTO 0); -- de MEM_TOPO
        pixel_esq : IN std_logic_vector(PIXEL_W - 1 DOWNTO 0); -- de MEM_ESQ
        pixel_orig : IN std_logic_vector(PIXEL_W - 1 DOWNTO 0); -- de MEM_ORIG
        pixel_canto : IN std_logic_vector(PIXEL_W - 1 DOWNTO 0); -- canto (entrada direta, sem memoria)

        -- Enderecos enviados as memorias
        end_topo : OUT std_logic_vector(END_VIZ_W - 1 DOWNTO 0); -- para MEM_TOPO
        end_esq : OUT std_logic_vector(END_VIZ_W - 1 DOWNTO 0); -- para MEM_ESQ
        end_pixel : OUT std_logic_vector(END_PIX_W - 1 DOWNTO 0); -- para MEM_ORIG

        -- Resultados
        residuo : OUT std_logic_vector(RESIDUO_W - 1 DOWNTO 0);
        residuo_valido : OUT std_logic; -- 'residuo' so deve ser lido quando este sinal = '1'
        modo_escolhido : OUT std_logic_vector(MODO_W - 1 DOWNTO 0);
        sad_min : OUT std_logic_vector(SAD_W - 1 DOWNTO 0);
        done : OUT std_logic
    );
END preditor_intra;

ARCHITECTURE rtl OF preditor_intra IS

    ---------------------------
    -- Sinais internos: BC-BO
    ---------------------------

    -- Controles: BC -> BO
    SIGNAL s_zera_cont_viz : std_logic;
    SIGNAL s_inc_cont_viz : std_logic;
    SIGNAL s_sel_viz : std_logic;
    SIGNAL s_zera_soma_dc : std_logic;
    SIGNAL s_ld_soma_dc : std_logic;
    SIGNAL s_ld_dc : std_logic;
    SIGNAL s_zera_cont_pix : std_logic;
    SIGNAL s_inc_cont_pix : std_logic;
    SIGNAL s_zera_sad : std_logic;
    SIGNAL s_ld_sad : std_logic;
    SIGNAL s_set_min_max : std_logic;
    SIGNAL s_ld_min : std_logic;
    SIGNAL s_zera_modo : std_logic;
    SIGNAL s_inc_modo : std_logic;
    SIGNAL s_sel_fase : std_logic;

    -- Status: BO -> BC
    SIGNAL s_fim_viz : std_logic;
    SIGNAL s_fim_bloco : std_logic;
    SIGNAL s_ultimo_modo : std_logic;

BEGIN

    ---------------------------
    -- BC: maquina de estados
    -- Ve apenas start/reset/clk e os status do BO.
    -- Gera done, residuo_valido e todos os controles do BO.
    ---------------------------
    u_bc : ENTITY work.preditor_bc
        PORT MAP(
            clk => clk,
            reset => reset,
            start => start,
            done => done,
            residuo_valido => residuo_valido,

            -- status do BO
            fim_viz => s_fim_viz,
            fim_bloco => s_fim_bloco,
            ultimo_modo => s_ultimo_modo,

            -- controles para o BO
            zera_cont_viz => s_zera_cont_viz,
            inc_cont_viz => s_inc_cont_viz,
            sel_viz => s_sel_viz,
            zera_soma_dc => s_zera_soma_dc,
            ld_soma_dc => s_ld_soma_dc,
            ld_dc => s_ld_dc,
            zera_cont_pix => s_zera_cont_pix,
            inc_cont_pix => s_inc_cont_pix,
            zera_sad => s_zera_sad,
            ld_sad => s_ld_sad,
            set_min_max => s_set_min_max,
            ld_min => s_ld_min,
            zera_modo => s_zera_modo,
            inc_modo => s_inc_modo,
            sel_fase => s_sel_fase
        );

    ---------------------------
    -- BO: caminho de dados
    -- Recebe os pixels das memorias, os controles do BC e devolve
    -- enderecos, residuo, modo escolhido, SAD minimo e os status.
    -- Os generics sao repassados do toplevel para manter tudo consistente.
    ---------------------------
    u_bo : ENTITY work.preditor_bo
        GENERIC MAP(
            PIXEL_W => PIXEL_W,
            END_VIZ_W => END_VIZ_W,
            END_PIX_W => END_PIX_W,
            RESIDUO_W => RESIDUO_W,
            SAD_W => SAD_W,
            MODO_W => MODO_W
        )
        PORT MAP(
            clk => clk,
            -- dados de entrada
            pixel_topo => pixel_topo,
            pixel_esq => pixel_esq,
            pixel_orig => pixel_orig,
            pixel_canto => pixel_canto,

            -- controles vindos do BC
            zera_cont_viz => s_zera_cont_viz,
            inc_cont_viz => s_inc_cont_viz,
            sel_viz => s_sel_viz,
            zera_soma_dc => s_zera_soma_dc,
            ld_soma_dc => s_ld_soma_dc,
            ld_dc => s_ld_dc,
            zera_cont_pix => s_zera_cont_pix,
            inc_cont_pix => s_inc_cont_pix,
            zera_sad => s_zera_sad,
            ld_sad => s_ld_sad,
            set_min_max => s_set_min_max,
            ld_min => s_ld_min,
            zera_modo => s_zera_modo,
            inc_modo => s_inc_modo,
            sel_fase => s_sel_fase,

            -- status para o BC
            fim_viz => s_fim_viz,
            fim_bloco => s_fim_bloco,
            ultimo_modo => s_ultimo_modo,

            -- saidas para o exterior
            end_pixel => end_pixel,
            end_topo => end_topo,
            end_esq => end_esq,
            residuo => residuo,
            modo_escolhido => modo_escolhido,
            sad_min => sad_min
        );

END ARCHITECTURE rtl;