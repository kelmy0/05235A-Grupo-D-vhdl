- **Nome do Grupo:** 05235A-Grupo-D
- **Alunos:** Chancel Olivier Sèdjro Affanchao, Pedro Joaquim Rocha Junes, Riquelme Costa Pantoja

## Descrição do Problema

Os vídeos digitais possuem enormes quantidades de informações repetidas e semelhantes num curto espaço da tela, o que aumenta demasiadamente o seu tamanho, principalmente para resoluções maiores como Quad-HD e 4K. Dentro de um mesmo quadro, pixels vizinhos costumam ter valores muito parecidos (redundância espacial), e é essa semelhança que os codificadores de vídeo exploram para reduzir a quantidade de dados necessária para representar o vídeo, mantendo-o o mais semelhante possível (aos olhos humanos) ao original.

O objetivo deste projeto é implementar em hardware a **predição intra** de blocos de 16 x 16 pixels do padrão H.264/AVC, etapa que antecede a compressão propriamente dita. A predição, por si só, não comprime o vídeo: ela apenas reestrutura os dados. Para cada bloco, o sistema estima seu conteúdo a partir dos pixels vizinhos já processados, usando os quatro modos de predição Intra 16x16 do padrão (Vertical, Horizontal, DC e Plano), escolhe o modo que erra menos e entrega o **resíduo** (original − predito), junto com o modo escolhido e o menor SAD obtido. Quando a predição é boa, o resíduo tem valores pequenos, concentrados perto de zero, o que o torna muito mais compressível pelas etapas seguintes do codec (transformada, quantização e codificação de entropia), que ficam fora do escopo deste projeto.

## Alterações em relação à Entrega 1 e 2

- **Os 4 modos de predição Intra 16x16 do H.264 implementados:** Vertical, Horizontal, DC e Plano (os modos diagonais pertencem à predição Intra 4x4 e não fazem parte do escopo).
- **Vizinhos sempre disponíveis:** não há tratamento de borda de quadro; os 16 pixels do topo, os 16 da esquerda e o pixel do canto superior esquerdo são assumidos válidos.
- **Vizinhos fornecidos externamente:** os 33 pixels vizinhos (16 do topo, 16 da esquerda e 1 do canto) pertencem a blocos adjacentes já processados e chegam por memória externa ou entrada direta; o sistema não os calcula.
- **Somente luminância (8 bits por pixel)**, um bloco 16x16 por vez.
- **Memórias externas ao sistema** (bloco original, vizinhos do topo e vizinhos da esquerda), com leitura combinacional (o dado aparece no mesmo ciclo em que o endereço é apresentado). O pixel do canto é uma entrada simples (`pixel_canto`), sem endereço, pois há um único valor por bloco.
- **Processamento de 1 pixel por ciclo**, sem armazenar o bloco original nem os blocos preditos dentro do sistema.
- **Saída do sistema:** o resíduo do melhor modo, o modo escolhido e o menor SAD encontrado (`sad_min`), e não o bloco predito. A compressão propriamente dita (transformada, quantização e codificação) fica fora do escopo.

## Descrição detalhada

### Objetivo do sistema

O sistema realiza a **predição intra** de um bloco 16x16 de luminância. Dado um bloco original e os pixels vizinhos já processados, ele escolhe qual dos quatro modos (Vertical, Horizontal, DC ou Plano) prevê melhor o bloco e entrega o **resíduo** (original − predito) desse modo, junto com a identificação do modo e o menor SAD obtido. Quando a predição acerta, o resíduo tem valores próximos de zero, o que facilita a compressão nas etapas seguintes do codec. Para reconstruir o bloco, o decodificador precisa apenas do modo e do resíduo: `original = predito + resíduo`.

### Entradas e saídas

O sistema não recebe o bloco inteiro de uma vez. Ele lê, pixel a pixel, três memórias externas, informando o endereço desejado e recebendo o dado correspondente. O pixel do canto superior esquerdo chega por uma entrada própria, sem endereço.

- **Entradas:** `clk`, `reset`, `start`, `pixel_orig[7:0]` (bloco original), `pixel_topo[7:0]` (vizinhos acima do bloco), `pixel_esq[7:0]` (vizinhos à esquerda do bloco) e `pixel_canto[7:0]` (vizinho do canto superior esquerdo, constante durante o bloco).
- **Saídas:** `end_pixel[7:0]`, `end_topo[3:0]` e `end_esq[3:0]` (endereços das memórias), `residuo[8:0]` (com sinal), `residuo_valido`, `modo_escolhido[1:0]` (00 = Vertical, 01 = Horizontal, 10 = DC, 11 = Plano), `sad_min[15:0]` (menor SAD encontrado, sem sinal) e `done`.

### Os vizinhos

Os vizinhos não fazem parte do bloco atual. São 16 pixels da linha imediatamente acima do bloco (`topo`), 16 pixels da coluna imediatamente à esquerda (`esq`) e o pixel do canto superior esquerdo (`canto`, posição `p[-1,-1]`), que só é usado pelo modo Plano. Eles pertencem a blocos adjacentes que já foram processados antes e são fornecidos por um sistema externo. O hardware não sabe como foram obtidos e apenas os lê.

### Modos de predição

Para o pixel na posição (linha `y`, coluna `x`) do bloco, com `x` e `y` de 0 a 15, o valor predito de cada modo é:

- **Vertical (00):** `topo[x]`, ou seja, o vizinho de cima da mesma coluna, repetido para baixo.
- **Horizontal (01):** `esq[y]`, ou seja, o vizinho da esquerda da mesma linha, repetido para a direita.
- **DC (10):** a média dos 32 vizinhos, igual para todos os pixels do bloco: `dc = (soma dos 16 do topo + soma dos 16 da esquerda + 16) >> 5`. O `+16` serve para arredondar e o deslocamento de 5 bits divide por 32.
- **Plano (11):** ajusta um plano inclinado aos vizinhos, de modo que cada pixel recebe um valor diferente. É o modo mais indicado para degradês suaves. Usando `topo[-1] = esq[-1] = canto`:

  ```
  H = Σ (j − 7) · topo[j]   para j = −1..15
  V = Σ (j − 7) · esq[j]    para j = −1..15
  a = 16 · ( esq[15] + topo[15] )
  b = ( 5·H + 32 ) >> 6
  c = ( 5·V + 32 ) >> 6

  pred[x,y] = Clip1( ( a + b·(x − 7) + c·(y − 7) + 16 ) >> 5 )
  ```

  `H` e `V` medem a inclinação horizontal e vertical estimadas a partir dos vizinhos, `a` é o valor-base obtido dos dois cantos distantes e `Clip1` limita o resultado à faixa 0 a 255. Essa forma de `H` e `V` equivale à definição do padrão H.264 (Intra_16x16 Plane): o termo `j = −1` usa o pixel do canto com peso −8 e o termo `j = 7` tem peso zero.

A predição depende **somente dos vizinhos**. O bloco original não participa dela, porque o decodificador não o possui e precisa conseguir refazer a mesma predição. O bloco original é usado apenas para medir o erro (SAD) e para calcular o resíduo.

### Funcionamento

1. **Preparação:** fora do sistema, o bloco original e os vizinhos são colocados nas memórias e na entrada do canto. Quando `start` é acionado, o hardware zera contadores e acumuladores e inicializa o menor SAD com o valor máximo.
2. **Cálculo do DC e dos parâmetros do Plano:** o hardware lê os vizinhos (um do topo e um da esquerda por ciclo, durante 16 ciclos) e, em paralelo, acumula a soma do DC e os somatórios ponderados `H` e `V`, além de guardar o valor `a`. No ciclo seguinte, calcula o valor DC e os parâmetros `b` e `c` (incluindo a contribuição do pixel do canto).
3. **Avaliação dos quatro modos:** para cada modo, em sequência (Vertical, Horizontal, DC, Plano), o hardware percorre os 256 pixels do bloco. Em cada ciclo ele lê o pixel original, calcula o valor predito do modo, subtrai, toma o valor absoluto e acumula o resultado. A soma final é o **SAD** do modo (soma das diferenças absolutas entre original e predito). O mesmo acumulador é reaproveitado entre os modos.
4. **Escolha do melhor modo:** ao final de cada modo, o SAD é comparado com o menor SAD encontrado até então. Se for estritamente menor, o hardware guarda esse SAD e o modo correspondente. Em caso de empate, permanece o primeiro modo testado (ordem V, H, DC, Plano). Ao final, o menor SAD fica disponível na saída `sad_min`.
5. **Geração do resíduo:** com o melhor modo definido, o hardware percorre o bloco mais uma vez e, a cada ciclo, calcula `original − predito` (agora com sinal, sem valor absoluto) e o coloca na saída `residuo`, acompanhado de `residuo_valido`. São 256 valores, enviados linha por linha. O `modo_escolhido` e o `sad_min` permanecem disponíveis durante e após o envio.
6. **Fim:** o sinal `done` é ativado, indicando que o bloco foi concluído e que o próximo pode ser carregado.

### Arquitetura (BO/BC)

O sistema é dividido em Bloco de Controle (BC) e Bloco Operativo (BO).

- **BC:** máquina de estados finitos (FSM) do tipo Moore. Recebe `start`, `reset`, `clk` e os sinais de status do BO; gera `done`, `residuo_valido` e os sinais de controle do BO.
- **BO (datapath):** contém os contadores de pixel, de vizinhos e de modo; o somador e os registradores do cálculo do DC; os acumuladores `H` e `V` e os registradores `A`, `B` e `C` do modo Plano, com seus multiplicadores, somadores e o bloco de Clip; o multiplexador de predição de quatro entradas (V, H, DC ou Plano); o subtrator, o módulo e o acumulador de SAD; o comparador de SAD; e os registradores que guardam o menor SAD e o melhor modo. Recebe os pixels e os controles, e gera os endereços, o resíduo, o modo escolhido e o menor SAD.
- **Status (BO → BC):** `fim_viz` (fim da leitura dos vizinhos), `fim_bloco` (fim da varredura dos 256 pixels) e `ultimo_modo` (último modo avaliado, ou seja, modo Plano).
- **Controle (BC → BO):** sinais de zerar e incrementar contadores, carregar registradores, inicializar o menor SAD e selecionar endereços e modo. Os mesmos sinais que controlam o DC (`zera_soma_dc`, `ld_soma_dc` e `ld_dc`) também controlam os registradores do modo Plano, portanto a FSM não ganhou estados nem sinais novos.

Os diagramas estão na pasta `diagramas/` (top-level, BO/BC, FSM e datapath).

### Desempenho

O processamento de um bloco leva cerca de 1311 ciclos de clock: um ciclo de preparação, 16 para a soma dos vizinhos (DC e somatórios do Plano), 1 para calcular o DC e os parâmetros do Plano, cerca de 258 para cada um dos quatro modos (256 pixels mais ciclos de preparação e comparação), 3 para a troca entre modos, 256 para a geração do resíduo e alguns ciclos de início e fim.

### Simulação

para rodar a simulação no questaSim, basta entrar pelo próprio app no diretorio do projeto na pasta `rtl/` e rodar o comando:

```bash
do run_testbenchs.do
```

após isso, todos os testbenchs serão executados.
