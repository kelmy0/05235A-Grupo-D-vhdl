LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

---------------------------
-- Somador sem sinal de largura N.
-- Gera uma saida de N + 1 bits para acomodar eventual carry out.
---------------------------
ENTITY unsigned_adder IS
    GENERIC (
        N : positive := 8 -- largura dos operandos de entrada
    );
    PORT (
        input_a : IN UNSIGNED(N - 1 DOWNTO 0); -- primeiro operando sem sinal
        input_b : IN UNSIGNED(N - 1 DOWNTO 0); -- segundo operando sem sinal
        sum : OUT UNSIGNED(N DOWNTO 0) -- soma estendida (N + 1 bits)
    );
END ENTITY unsigned_adder;

ARCHITECTURE arch OF unsigned_adder IS
BEGIN
    -- Redimensiona ambos para N + 1 bits antes de somar para nao perder o carry
    sum <= resize(input_a, N + 1) + resize(input_b, N + 1);
END ARCHITECTURE arch;

------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

---------------------------
-- Multiplexador 2 para 1 parametrizavel de N bits.
-- Seleciona in_1 quando sel = '1' e in_0 quando sel = '0'.
---------------------------
ENTITY mux_2to1 IS
    GENERIC (
        N : positive := 8 -- largura do barramento
    );
    PORT (
        sel : IN std_logic; -- sinal de selecao
        in_0 : IN std_logic_vector(N - 1 DOWNTO 0); -- entrada selecionada em '0'
        in_1 : IN std_logic_vector(N - 1 DOWNTO 0); -- entrada selecionada em '1'
        y : OUT std_logic_vector(N - 1 DOWNTO 0) -- saida selecionada
    );
END ENTITY mux_2to1;

ARCHITECTURE behavior OF mux_2to1 IS
BEGIN
    y <= in_1 WHEN sel = '1' ELSE
         in_0;
END ARCHITECTURE behavior;

------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

---------------------------
-- Registrador sem sinal com enable sincrono na borda de subida do clock.
-- Mantem o valor anterior quando enable = '0'.
---------------------------
ENTITY unsigned_register IS
    GENERIC (
        N : positive := 8 -- largura do registrador
    );
    PORT (
        clk : IN std_logic; -- clock do sistema
        enable : IN std_logic; -- habilita escrita quando '1'
        d : IN UNSIGNED(N - 1 DOWNTO 0); -- dado de entrada
        q : OUT UNSIGNED(N - 1 DOWNTO 0) := (OTHERS => '0') -- saida registrada
    );
END ENTITY unsigned_register;

ARCHITECTURE behavior OF unsigned_register IS
BEGIN
    PROCESS (clk)
    BEGIN
        IF rising_edge(clk) THEN
            IF enable = '1' THEN
                q <= d; -- grava novo valor apenas quando habilitado
            END IF;
        END IF;
    END PROCESS;
END ARCHITECTURE behavior;

------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

---------------------------
-- Registrador com sinal (SIGNED) e enable sincrono na borda de subida do clock.
-- Usado para grandezas que podem assumir valores negativos (ex.: H, V, b, c).
---------------------------
ENTITY signed_register IS
    GENERIC (
        N : positive := 8 -- largura com sinal em complemento de dois
    );
    PORT (
        clk : IN std_logic; -- clock do sistema
        enable : IN std_logic; -- habilita escrita quando '1'
        d : IN SIGNED(N - 1 DOWNTO 0); -- dado de entrada com sinal
        q : OUT SIGNED(N - 1 DOWNTO 0) := (OTHERS => '0') -- saida registrada
    );
END ENTITY signed_register;

ARCHITECTURE behavior OF signed_register IS
BEGIN
    PROCESS (clk)
    BEGIN
        IF rising_edge(clk) THEN
            IF enable = '1' THEN
                q <= d; -- atualiza o valor armazenado na borda de subida
            END IF;
        END IF;
    END PROCESS;
END ARCHITECTURE behavior;