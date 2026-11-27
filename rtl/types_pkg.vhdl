LIBRARY ieee;
USE ieee.std_logic_1164.ALL;

---------------------------
-- Pacote com as constantes de largura (valores PADRAO dos generics).
-- Todas as entidades usam estes valores como default, entao a largura de
-- cada barramento fica definida em UM unico lugar.
---------------------------
PACKAGE types_pkg IS

    -- Cada pixel tem 8 bits (luminancia 0..255)
    CONSTANT PIXEL_W_PADRAO : positive := 8;

    -- Endereco dentro de uma linha/coluna de vizinhos (16 vizinhos -> 4 bits)
    -- Usado por end_topo e end_esq
    CONSTANT END_VIZ_W_PADRAO : positive := 4;

    -- Endereco dentro do bloco 16x16 (256 pixels -> 8 bits)
    -- Usado por end_pixel (MEM_ORIG)
    CONSTANT END_PIX_W_PADRAO : positive := 8;

    -- Residuo = pixel_orig - pixel_predito. Diferenca de dois valores de
    -- 8 bits sem sinal precisa de 9 bits (com sinal): faixa [-255,+255]
    CONSTANT RESIDUO_W_PADRAO : positive := 9;

    -- SAD de um bloco 16x16: 256 * 255 = 65280 cabe em 16 bits
    CONSTANT SAD_W_PADRAO : positive := 16;

    -- Numero do modo de predicao (4 modos -> 2 bits)
    CONSTANT MODO_W_PADRAO : positive := 2;

END PACKAGE types_pkg;