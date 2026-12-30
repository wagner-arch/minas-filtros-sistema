# Maquete das Campanhas — como abrir e o caminho de cada tela (para o vídeo)

Para o Oráculo gravar o vídeo tutorial narrado das Campanhas. Preparado pela aba Financeiro em 30/12/2026.

**É só maquete.** Campanhas ainda NÃO está programada; as decisões do Wagner de 30/12 estão em `interno/campanhas-continuar.md`. Esta cópia:
- abre sozinha em **modo demonstração** ("Modo demonstração — os dados desta sessão não estão sendo salvos");
- **não tem endereço nem chave do banco** (foram tirados da cópia) e não carrega o `adapter.js`: não fala com o banco nem que alguém tente;
- usa só **dados inventados**: "Cliente Exemplo …", "Purificador Demonstração Alfa", "Refil Demonstração Beta", e os nomes do gerador de dados de teste do próprio sistema (Wagner, Carol, Jaqueline, …). Nenhum cliente real;
- mostra "MAQUETE" pequeno no canto de cima, em todas as telas;
- já tem a **decisão 6**: no cadastro do produto o campo "Campanhas" é só leitura.

Arquivo: `interno/para-oraculo/campanhas-maquete/sistema-minas.html` (cópia da v740 com a maquete dentro). **Não precisa de nenhum outro arquivo**: a maquete está embutida no próprio HTML. Com internet, as fontes carregam; sem internet abre igual, com outra fonte.

## 1. Como abrir

1. Abra o `sistema-minas.html` no Chrome (dois cliques no arquivo, ou arraste para o Chrome). Não precisa de servidor.
2. Espere uns 8 segundos. Sozinho, ele: gera os dados de teste (aviso "Dados de teste gerados."), entra como **Administrador** e abre a lista de **Campanhas**.
3. **Celular (390 px):** no Chrome, F12 → botão de celular (Ctrl+Shift+M) → largura **390**, altura **844** → **recarregue (F5)** com a página já estreita. A maquete decide computador ou celular pela largura no momento em que desenha; trocou a largura, recarregue.
4. **Recomeçar do zero:** F5 (ou "Recomeçar a maquete" no painel). Nada fica guardado de uma vez para outra.

### Painel "Cenas da maquete"
- Botão pequeno **"Cenas da maquete"** no canto de baixo, à esquerda. Ele abre a lista de cenas (A1 a A7 do Administrador, V1 a V3 do Vendedor); cada cena já troca o usuário e deixa a tela pronta.
- Para gravar sem o painel: **"Esconder este painel"**, ou a tecla **M** (esconde e mostra).
- Pelo endereço, abrindo já na cena e sem painel: `sistema-minas.html#cena=V2&sempainel` (cenas: A1…A7, V1…V3). O F5 com esse endereço repete a cena.
- No console do Chrome: `MQcena("A4")`.

## 2. Usuários de demonstração

| Papel | Usuário | Quando entra |
|---|---|---|
| **Administrador** | **Wagner** (perfil Administrador) | abertura e cenas A1–A7; vê o menu "Campanhas" |
| **Vendedor** | **Carol** (perfil Vendedor) | cenas V1–V3; o menu "Campanhas" some para ela |

São usuários do gerador de dados de teste do sistema. As cenas trocam o usuário sozinhas; não precisa trocar à mão. O nome aparece no topo (computador) e na marca-d'água "Carol · Minas Filtros · 30/12/2026" (celular).

## 3. Administrador (computador)

### A1 — Lista de Campanhas
- **Caminho:** menu lateral, grupo **Configurações** → **"Campanhas"** (entre "Centros de Custo" e "Configurações de Meta"). Também é a tela da abertura.
- **Na tela:** título "Campanhas"; quadros "Ativas", "Agendadas", "Pausadas", "Vendas com campanha no mês"; caixas **"Todas as situações"** e **"Todos os tipos"**, campo **"Nome da campanha"**; botões **"Resultados"** e **"Nova campanha"**.
- Cada linha mostra só **"Editar"** ("Ver" na encerrada) e o botão **"…"**. O "…" abre o menu da linha:
  - ativa ou agendada: "Pausar", "Duplicar", "Encerrar" e, apagados, "Arquivar" (só depois de encerrada) e "Apagar" (tem vendas: não se apaga);
  - pausada: "Religar", "Duplicar", "Encerrar";
  - rascunho: **"Ligar"**, "Duplicar", "Apagar" (nunca usada: pode apagar);
  - encerrada: "Duplicar", "Arquivar", "Apagar" apagado.
- No roteiro a lista começa com 6 campanhas: a "Dia do Consumidor" nasce na cena A2.

### A2 — Criar campanha Normal "até um limite", salvar rascunho e ativar
1. **"Nova campanha"** → janela **"Nova campanha"** ("Campanha nova nasce como Rascunho: não aparece na venda até ser ligada.").
2. Campos, já preenchidos com o exemplo, em 2 colunas: **"Nome"** (Dia do Consumidor), **"Descrição curta (o vendedor vê)"**, **"Tipo"** = Normal, **"Jeito do desconto"** = Até um limite (escolhendo "Fixo", o texto de ajuda embaixo muda na hora), **"Início (data)"**, **"Início (hora)"**, **"Fim (data, opcional)"**, **"Fim (hora)"**, **"Onde o desconto entra"** = O vendedor escolhe, **"Produtos"** = Por grupo (ao lado, o link pequeno **"Excluir um produto"**), **"Desconto geral"** = até 8%, **"% que conta"** = 70%, **"Limite por cliente"** = 1 por ano, **"Teto por pedido (opcional)"**.
3. Quadro **"Produtos e regras"**: mostra só o resumo "Por grupo: Purificadores e Refis · até 8% · conta 70%". Clique em **"Ver a tabela ▸"** para abrir (geral, grupo Purificadores, grupo Refis) e em **"Fechar ▾"** para fechar.
4. **"Salvar como rascunho"** → aviso "Rascunho salvo: não aparece na venda até ser ligado." e a linha **"Dia do Consumidor"** aparece na lista como **Rascunho**.
5. **Ativar:** na linha "Dia do Consumidor", **"…"** → **"Ligar"** → janela **"Ligar a campanha"** ("Começa em 15/03/2027 às 08:00. Até lá fica Agendada…") → **"Ligar"**. A linha vira **Agendada**, o quadro "Agendadas" passa de 1 para 2 e aparece o aviso "Campanha ligada: fica Agendada até 15/03/2027 às 08:00."
- Cena pronta: **A2** (abre a janela do passo 1).

### A3 — Criar Aniversariante
1. **"Nova campanha"** → na caixa **"Tipo"**, escolha **"Aniversariante"**. O formulário se preenche sozinho ("Tipo Aniversariante escolhido: os campos vêm preenchidos e podem ser mudados. Serviço fica fora."): Jeito do desconto = Fixo, 10%, % que conta 60%, Onde o desconto entra = No total, Limite por cliente = 1 por aniversário, **"Dias para o cliente responder"** = 7 e **"Dias para comprar, da resposta"** = 15.
2. Quadro **"Libera só quando"** → **"Ver as 5 condições ▸"**: data de nascimento gravada antes da mensagem; mensagem de aniversário registrada neste ano; cliente respondeu em até 7 dias; venda em até 15 dias da resposta; ainda não usada neste aniversário. **"Fechar ▾"** fecha.
3. "Produtos e regras" → "Ver a tabela ▸" (fixo 10% · conta 60%).
4. **"Salvar como rascunho"** (só o aviso: a Aniversariante já existe na lista) ou **"Cancelar"**.
- Cena pronta: **A3**.

### A4 / A5 — Editar campanha com venda ("era / fica")
1. Linha **"Virada de Ano"** → **"Editar"** → janela **"Editar campanha"** ("● Ativa · 12 vendas · desconto, % que conta e tipo valem só para venda nova"), com o aviso de que a "Refil em Dobro" também cobre o grupo Refis e o link "Ver o histórico da campanha".
2. **"Salvar"** → janela **"Confirmar alterações"** (Campanha "Virada de Ano" · já tem 12 vendas): **Fim** 15/01/2027 18:00 → 31/01/2027 18:00; **Desconto do grupo Purificadores** até 12% → até 10%; **% que conta** 70% → 60% (o "era" riscado, o "fica" em negrito) e o aviso "Desconto e % que conta valem só para venda NOVA. As 12 vendas já feitas continuam com a regra delas."
3. **"Confirmar e salvar"** → aviso "Salvo. As 12 vendas já feitas continuam com a regra delas." **"Voltar"** volta à janela de edição.
- **Atenção:** a janela "era / fica" mostra sempre essas 3 mudanças de exemplo; o que for digitado no formulário não muda nada.
- "Editar" da linha "Aniversariante" abre a Aniversariante ("Editar campanha", 5 vendas). As outras linhas só avisam "Na maquete, abra a Virada de Ano ou a Aniversariante."
- Cenas prontas: **A4** (janela de edição) e **A5** (janela era / fica).

### A6 — Produto com o campo "Campanhas" só leitura (decisão 6)
1. Menu lateral → **"Produtos"** → na busca **"Buscar por nome, nome popular ou código"** digite **Alfa** → clique na linha **"Purificador Demonstração Alfa"**.
2. Role até o campo **"Campanhas · só leitura · Minas Filtros"**: uma linha por campanha em que o produto está, sem caixinha nem busca:
   - "Virada de Ano": Pelo grupo Purificadores, até 12% · conta 60% (regra deste produto); 26/12 a 15/01; Ativa;
   - "Aniversariante": Pelo grupo Purificadores, fixo 10% · conta 60%; sem fim; Ativa;
   - "Campanha antiga (abaixo da 70%)": Escolhido na campanha, até R$ 1.490,00 · conta 50%; sem prazo; Ativa.
   Embaixo: "Para incluir ou tirar este produto de uma campanha, abra a campanha na aba Campanhas (grupo, subgrupo, escolhidos ou exclusão). Aqui só se vê."
3. Cada linha tem o link **"Abrir a campanha"**: na Virada de Ano e na Aniversariante abre a janela da campanha na aba Campanhas.
- Logo acima fica o aviso amarelo "Campanha antiga ligada. Entre R$ 1.490,00 e R$ 2.099,99 a comissão conta 50%: é o % que está na campanha…" (o % vem da campanha, não é fixo).
- Cena pronta: **A6**.

### A7 — Resultados e funil
1. Na lista, **"Resultados"** → tela **"Resultados das campanhas"**: caixas "Aniversariante" e "Dezembro de 2026", botões "Comparar duas" e "Imprimir"; quadros **"Vendas"** 5, **"Total vendido"** R$ 13.500,00, **"Desconto dado"** R$ 1.500,00, **"Base de comissão"** R$ 8.100,00.
2. **"Funil do aniversariante":** mensagens enviadas 40 → não responderam em 7 dias 26 → responderam no prazo 14 (9 WhatsApp automático · 3 novo atendimento · 2 informado pelo vendedor) → compraram com a campanha 5 (1 liberado pelo Administrador) → ainda no prazo 3 → perderam o prazo de 15 dias 6.
3. Tabelas **"Por vendedor"** e **"Por produto"**.
4. Para voltar: menu lateral → **"Campanhas"**.
- Cena pronta: **A7**.

## 4. Vendedor (celular 390 px)

Ponha o Chrome em 390 × 844 e recarregue em `sistema-minas.html#cena=V1`; a Carol entra sozinha.

### V1 — Aniversariantes → "Cliente respondeu"
1. Barra de baixo **"Menu"** → **"Aniversariantes"**. A maquete deixa os filtros em "Este mês" e a busca em "Exemplo": **4 aniversariantes**, em cartões:
   - "Cliente Exemplo Davi Rocha" 05/12: **Perdeu o prazo · sem resposta até 12/12** (vermelho);
   - "Cliente Exemplo Carla Dias" 26/12: **Respondeu 28/12 · WhatsApp automático** (verde), comprar até 12/01;
   - "Cliente Exemplo Ana Prado" 27/12: **Aguardando resposta até 03/01** (laranja), com o botão **"Cliente respondeu"**;
   - "Cliente Exemplo Bruno Lima" 29/12: **Respondeu 29/12 · novo atendimento** (verde).
2. No cartão da Ana: **"Cliente respondeu"** → janela **"Cliente respondeu"**: **"Por onde respondeu \*"** (Outro número de WhatsApp, Instagram, Na loja, Ligação) e **"Data da resposta \*"** (30/12/2026), com a ajuda "Nunca futura, nunca antes de 27/12 (a mensagem) e nunca depois de 03/01 (7 dias)…" e a nota "A resposta pelo WhatsApp do sistema entra sozinha, como 'WhatsApp automático'."
3. **"Registrar resposta"** → o cartão da Ana fica **"Respondeu 30/12 · informado pelo vendedor"**, o botão some e aparece o aviso "Resposta registrada: a campanha Aniversariante fica liberada para esta cliente."
- Cena pronta: **V1**.

### V2 — Pedido que nasce em 2.990,00 → "Campanhas disponíveis"
- **Só pela cena V2** (o Novo Pedido da maquete não se monta pelo "+ Novo"). Ela abre o **Novo Pedido** da "Cliente Exemplo Davi Rocha", na etapa 2, com 1× Purificador Demonstração Alfa (nasceu em **R$ 2.990,00**, acima do mínimo da 100%, que é R$ 2.700,00) e 1× Refil Demonstração Beta (R$ 300,00): total **R$ 3.290,00**.
1. Cartão **"Campanhas disponíveis"**: "1 disponível para este pedido · 1 travada para este cliente · uma campanha por pedido" → **"Ver campanhas"**.
2. Janela **"Campanhas disponíveis"** ("Cliente Exemplo Davi Rocha · 2 produtos · só as ativas, no prazo, desta empresa"):
   - **"Virada de Ano"** — Até 10% · até 15/01 18:00 · no total ou em um produto — **Liberada** — botão **"Aplicar"**;
   - **"Aniversariante"** — **Travada · não respondeu o parabéns até 12/12 (7 dias)** — "Só o Administrador libera, com motivo." (sem botão).
   - **"Fechar"** fecha.

### V2 (continuação) — Aplicar "no total" e trocar para "em um produto"
1. **"Aplicar"** (Virada de Ano) → janela **"Aplicar: Virada de Ano"**: botões **"No total"** (marcado) e **"Em um produto"**, campo **"Desconto (até 10%)"**; cada item "era → fica" a partir do mínimo da 100% (Alfa R$ 2.700,00 → R$ 2.430,00; Beta R$ 300,00 → R$ 270,00), **"Desconto Virada de Ano − R$ 300,00"** e **"Total da venda R$ 3.290,00 → R$ 2.700,00"**.
2. **"Aplicar"** → o cartão vira **"Campanha Virada de Ano · até 10%"** ("No total: dividido entre os produtos da campanha"), com os botões **"Trocar onde entra"** e **"Tirar campanha"**; o "Total da venda" do pedido muda junto.
3. **"Trocar onde entra"** → a mesma janela → **"Em um produto"** → aparece **"Qual produto"** (Purificador Demonstração Alfa). O Alfa mostra "nasceu em R$ 2.990,00 · desce para o mínimo da 100% antes da campanha", **"Desconto Virada de Ano − R$ 270,00"** (só a campanha) e **"Total da venda R$ 3.290,00 → R$ 2.730,00"** → **"Aplicar"**.
4. **"Tirar campanha"** → o cartão volta a "Campanhas disponíveis" com "Campanha tirada. O total voltou para R$ 3.290,00."

### V3 — Aplicar Aniversariante (travado em 10%)
- **Cena V3:** Novo Pedido da "Cliente Exemplo Carla Dias" (respondeu 28/12), com Alfa R$ 2.700,00 e Beta R$ 300,00: total **R$ 3.000,00**.
1. "Campanhas disponíveis": "2 disponíveis para este pedido" → **"Ver campanhas"** → "Aniversariante" **"Liberada · respondeu 28/12 pelo WhatsApp automático"** → **"Aplicar"** (o da linha Aniversariante).
2. Janela **"Aplicar: Aniversariante"**: "No total" marcado e **"Em um produto" apagado** ("Esta campanha entra só no total."); campo **"Desconto"** em **10%** cinza, com "Travado em 10% (fixo): o vendedor não digita."; "Desconto Aniversariante − R$ 300,00"; "Total da venda R$ 3.000,00 → R$ 2.700,00".
3. **"Aplicar"** → cartão **"Campanha Aniversariante · 10% fixo"**, só com **"Tirar campanha"** (sem "Trocar onde entra").
4. **"Tirar campanha"** → volta a "Campanhas disponíveis", total R$ 3.000,00.

## 5. O que a maquete NÃO faz (para não estranhar na gravação)
- Nada é gravado. Botões sem papel no roteiro (Pausar, Duplicar, Encerrar, Atendimento, Comparar duas, Imprimir, links de histórico) só mostram o aviso "Maquete: nada é gravado."
- O que se digita nos campos não muda as contas: valores, "era / fica" e totais são os do exemplo.
- O resto do sistema é o modo demonstração de sempre, com os dados de teste; fora das telas acima nada é da maquete. Não clique em "Apagar dados de teste" (Configurações).
- A janela "Autorização" dos dados de teste, o aviso de agenda e o parabéns automático ficam escondidos para não cobrir a maquete.

## 6. Como esta cópia foi feita (para conferência)
Cópia da `sistema-minas.html` da main **v740** com:
1. `window.MODO_DEMO_MF=true` antes do sistema;
2. endereço e chave do banco em branco e sem o `supabase/adapter.js`;
3. um gancho de demonstração (`window.__T`) logo depois do `window.__irMF`;
4. no fim, o código da maquete (desenho das telas, dados inventados, painel de cenas e os cliques), que só roda nesta cópia.

A main não foi mexida. Os arquivos que montam a cópia ficam na pasta interna da maquete (`interno/maquete-campanhas/`: `maquete.js`, `roteiro-video.js`, `montar-para-oraculo.js`), fora deste ramo.
