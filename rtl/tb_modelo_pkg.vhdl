LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;
USE ieee.math_real.ALL;

LIBRARY work;
USE work.types_pkg.ALL;

---------------------------
-- Pacote de apoio aos testbenches (NAO sintetizavel).
-- Contem o MODELO DE REFERENCIA da predicao intra 16x16 (V, H, DC, Plano),
-- escrito direto a partir das formulas do README, em aritmetica de inteiros.
-- Todas as larguras/tamanhos derivam das constantes de types_pkg, entao os
-- testbenches continuam consistentes se types_pkg mudar.
---------------------------
PACKAGE tb_modelo_pkg IS

    -- Derivados de types_pkg
    CONSTANT LADO : INTEGER := 2 ** END_VIZ_W_PADRAO; -- 16 (vizinhos por borda / lado do bloco)
    CONSTANT N_PIX : INTEGER := 2 ** END_PIX_W_PADRAO; -- 256 pixels no bloco
    CONSTANT PIX_MAX : INTEGER := 2 ** PIXEL_W_PADRAO - 1; -- 255
    CONSTANT SAD_MAX : INTEGER := 2 ** SAD_W_PADRAO - 1; -- valor de inicializacao do menor SAD
    CONSTANT N_MODOS : INTEGER := 2 ** MODO_W_PADRAO; -- 4

    TYPE viz_t IS ARRAY (0 TO LADO - 1) OF INTEGER; -- vizinhos topo[0..15] / esq[0..15]
    TYPE blk_t IS ARRAY (0 TO N_PIX - 1) OF INTEGER; -- bloco, indice = y*LADO + x (linha a linha)

    -- Parametros calculados a partir dos vizinhos
    TYPE params_t IS RECORD
        dc : INTEGER;
        a : INTEGER;
        b : INTEGER;
        c : INTEGER;
    END RECORD;

    TYPE resultado_t IS RECORD
        modo : INTEGER; -- 0=V 1=H 2=DC 3=Plano
        sad : INTEGER; -- menor SAD
        residuo : blk_t; -- orig - predito do melhor modo
    END RECORD;

    FUNCTION clip1(v : INTEGER) RETURN INTEGER;
    FUNCTION shr_floor(v : INTEGER; n : NATURAL) RETURN INTEGER; -- >> aritmetico (piso)
    FUNCTION calc_params(topo, esq : viz_t; canto : INTEGER) RETURN params_t;
    FUNCTION pred_pixel(m, x, y : INTEGER; topo, esq : viz_t; p : params_t) RETURN INTEGER;
    FUNCTION modelo(orig : blk_t; topo, esq : viz_t; canto : INTEGER) RETURN resultado_t;
    FUNCTION pix_slv(v : INTEGER) RETURN STD_LOGIC_VECTOR;

    -- inteiro aleatorio em [lo, hi]
    PROCEDURE rnd(VARIABLE s1, s2 : INOUT POSITIVE; lo, hi : INTEGER; VARIABLE r : OUT INTEGER);

END PACKAGE tb_modelo_pkg;

PACKAGE BODY tb_modelo_pkg IS

    FUNCTION clip1(v : INTEGER) RETURN INTEGER IS
    BEGIN
        IF v < 0 THEN
            RETURN 0;
        ELSIF v > PIX_MAX THEN
            RETURN PIX_MAX;
        ELSE
            RETURN v;
        END IF;
    END FUNCTION;

    -- floor(v / 2**n), igual a um deslocamento aritmetico a direita
    FUNCTION shr_floor(v : INTEGER; n : NATURAL) RETURN INTEGER IS
        VARIABLE d : INTEGER := 2 ** n;
    BEGIN
        IF v >= 0 THEN
            RETURN v / d;
        ELSE
            RETURN - ((- v + d - 1) / d);
        END IF;
    END FUNCTION;

    FUNCTION calc_params(topo, esq : viz_t; canto : INTEGER) RETURN params_t IS
        VARIABLE p : params_t;
        VARIABLE soma, h, v : INTEGER := 0;
    BEGIN
        h := - 8 * canto; -- j = -1: peso (-1 - 7) = -8
        v := - 8 * canto;
        FOR j IN 0 TO LADO - 1 LOOP
            soma := soma + topo(j) + esq(j);
            h := h + (j - 7) * topo(j);
            v := v + (j - 7) * esq(j);
        END LOOP;
        p.dc := (soma + 16) / 32; -- (soma + 16) >> 5
        p.a := 16 * (esq(LADO - 1) + topo(LADO - 1));
        p.b := shr_floor(5 * h + 32, 6);
        p.c := shr_floor(5 * v + 32, 6);
        RETURN p;
    END FUNCTION;

    FUNCTION pred_pixel(m, x, y : INTEGER; topo, esq : viz_t; p : params_t) RETURN INTEGER IS
    BEGIN
        CASE m IS
            WHEN 0 => RETURN topo(x);
            WHEN 1 => RETURN esq(y);
            WHEN 2 => RETURN p.dc;
            WHEN OTHERS => RETURN clip1(shr_floor(p.a + p.b * (x - 7) + p.c * (y - 7) + 16, 5));
        END CASE;
    END FUNCTION;

    FUNCTION modelo(orig : blk_t; topo, esq : viz_t; canto : INTEGER) RETURN resultado_t IS
        VARIABLE r : resultado_t;
        VARIABLE p : params_t;
        VARIABLE s : INTEGER;
        VARIABLE melhor : INTEGER := SAD_MAX; -- inicializa com o maior valor
    BEGIN
        p := calc_params(topo, esq, canto);
        r.modo := 0;
        FOR m IN 0 TO N_MODOS - 1 LOOP -- ordem V, H, DC, Plano
            s := 0;
            FOR i IN 0 TO N_PIX - 1 LOOP
                s := s + abs(orig(i) - pred_pixel(m, i MOD LADO, i / LADO, topo, esq, p));
            END LOOP;
            IF s < melhor THEN -- estritamente menor: empate fica com o primeiro
                melhor := s;
                r.modo := m;
            END IF;
        END LOOP;
        r.sad := melhor;
        FOR i IN 0 TO N_PIX - 1 LOOP
            r.residuo(i) := orig(i) - pred_pixel(r.modo, i MOD LADO, i / LADO, topo, esq, p);
        END LOOP;
        RETURN r;
    END FUNCTION;

    FUNCTION pix_slv(v : INTEGER) RETURN STD_LOGIC_VECTOR IS
    BEGIN
        RETURN STD_LOGIC_VECTOR(to_unsigned(v, PIXEL_W_PADRAO));
    END FUNCTION;

    PROCEDURE rnd(VARIABLE s1, s2 : INOUT POSITIVE; lo, hi : INTEGER; VARIABLE r : OUT INTEGER) IS
        VARIABLE u : REAL;
    BEGIN
        uniform(s1, s2, u);
        r := lo + INTEGER(floor(u * REAL(hi - lo + 1)));
        IF r > hi THEN
            r := hi;
        END IF;
    END PROCEDURE;

END PACKAGE BODY tb_modelo_pkg;
