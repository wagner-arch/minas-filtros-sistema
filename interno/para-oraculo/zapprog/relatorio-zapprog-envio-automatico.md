# Mensagem programada com ENVIO AUTOMÁTICO — relatório (28/12/2026)

Aba Financeiro. **Ainda não publicado.** O número vai ser o do main + 1 na hora (hoje seria a v731).
Nada foi aplicado no banco e nenhuma função foi publicada: isso fica com o Wagner.

## 1. O que a pessoa vê

- **Janela do WhatsApp → "Programar para enviar depois":** apareceu a caixinha **"Enviar sozinho na hora marcada"**, que já vem marcada.
  - Se o WhatsApp de quem vai enviar estiver desconectado, aparece o aviso: "Seu WhatsApp está desconectado. Conecte para a mensagem sair sozinha." e o botão Conectar. **Não trava:** a mensagem é programada mesmo assim.
  - Quando quem envia é outra pessoa, o sistema pergunta ao servidor se ela está conectada e avisa: "O WhatsApp de … está desconectado. Peça para conectar…".
  - Desmarcada a caixinha, a mensagem funciona como hoje: na hora, aparece no sino e sai com 1 clique.
- **Tela nova "Mensagens programadas"** (menu Comercial, entre Funil de Vendas e Metas). É de todo colaborador, menos prestador. Cada um vê as suas — as que programou e as que vai enviar —, e a gestão vê todas. Mostra só a empresa aberta.
  - Filtros: Programadas · Precisa de você · Enviadas · Canceladas, cada um com a contagem.
  - Busca por cliente.
  - Botão "Conferir no banco".
  - Cada linha mostra: a situação (Programada, Tentando de novo, Precisa de você…); se é automática, de 1 clique ou antiga; dia e hora; quando a mensagem foi empurrada para o horário de envio, também quando vai sair; de quem é o WhatsApp; quem programou; o motivo; e o começo do texto.
- **Janela da mensagem** (toque na linha, no sino ou na ficha do cliente): a situação lida NO BANCO na hora, o texto, o dia, a hora, quem envia, os botões e o histórico.

| Situação | Botões |
|---|---|
| Programada / Tentando de novo | Enviar agora · Salvar alterações · Reprogramar · Desligar (ou Ligar) o automático · Cancelar · Excluir |
| Precisa de você | Enviar agora · Salvar alterações · Reprogramar · Cancelar · Excluir |
| Enviando / Enviada / Excluída | nenhum |
| Cancelada | Reprogramar · Excluir |
| Mensagem antiga | Enviar pelo WhatsApp (1 clique) · Ligar o envio automático |

- Só quem programou, quem vai enviar e o Administrador da empresa da mensagem mexem nela. Os outros abrem e só veem, com o aviso "Só quem programou, quem vai enviar e o Administrador mexem nesta mensagem.".
- Cancelar e Excluir pedem confirmação.
- **Toda ação vai ao servidor, que confere a situação no banco.** Se o robô já enviou enquanto a janela estava aberta, a resposta é "Não dá: a mensagem está já enviada.", a tela passa a mostrar a situação do banco e os botões somem.
- **Enviar agora** também passa pelo servidor, no celular e no computador, com as mesmas conferências e a mesma trava. Desconectado, abre o "Conectar" e, conectando, tenta de novo.
- **Sino:**
  - "Mensagem programada precisa de você", para quem envia; quando a pessoa saiu da empresa, vai para o Administrador.
  - "Conecte o seu WhatsApp para enviar a mensagem programada para … às hh:mm", quando o servidor já deu o aviso, ou quando a mensagem está tentando de novo, e o WhatsApp continua desconectado. Some sozinho ao conectar.
  - A mensagem automática nunca aparece no sino para enviar, porque é do robô.
  - A de 1 clique aparece na hora, como hoje.
- **Ficha do cliente:** um quadro "Mensagens programadas" acima das abas, com a situação de cada uma (até 8). Tocar abre a janela da mensagem.
- **Mensagens antigas** (programadas antes desta versão): **nunca saem sozinhas.** Continuam no sino com 1 clique. Na janela de cada uma há "Ligar o envio automático", uma por uma; o servidor confere tudo de novo e passa a cuidar dela.

## 2. Como ficaram os horários (pergunta 1 dele)

- **Envio: das 7h às 21h, horário de Brasília.** Sábado envia normal.
  - Domingo e feriado esperam o próximo dia útil, às 7h. Os feriados vêm da tela Feriados da empresa da mensagem (`feriados` na MF, `wf:feriados` na WF); sem lista cadastrada, valem os nacionais.
  - Programada para depois das 21h, sai no próximo dia útil às 7h.
  - Programada antes das 7h, sai às 7h.
  - Na lista aparece "29/12 às 22:00 (sai 30/12 às 07:00)".
- **Aviso de WhatsApp desconectado: 30 minutos antes**, pelo mesmo caminho do lembrete do ponto (celular), mais o sino.
  - Se 30 minutos antes cairia antes das 7h (mensagem das 7h às 7h29), o aviso vai **às 20h do último dia antes da mensagem que não seja domingo nem feriado**. Exemplos:
    - mensagem de segunda às 7h10 → aviso no sábado às 20h;
    - mensagem de terça às 7h10, com segunda feriado → aviso no sábado às 20h.
  - Se esse "20h" ficar a **mais de 48 h** da mensagem (por exemplo, feriado emendado), o aviso vai **às 7h do próprio dia da mensagem**.
  - **Nunca entre 21h e 7h.** Se a hora do aviso cair nesse intervalo (por exemplo, programada às 22h para as 7h10 do dia seguinte), ele sai às 7h.
  - Um aviso por mensagem, mesmo com dois robôs ao mesmo tempo.
  - Se a pessoa já estiver conectada na hora do aviso, não avisa e só anota no histórico do banco.

## 3. Antes de enviar, o robô confere de novo (de minuto em minuto)

1. Se está dentro do horário (item 2).
2. Se ainda está programada para agora: a agenda pode ter mudado a atividade.
   - Mudaram dia, hora, quem envia ou texto: o robô acerta e espera a nova hora.
   - Finalizada ou cancelada na agenda: vira Cancelada.
3. Se **o cliente mandou mensagem depois que ela foi programada**, não envia: vira "Precisa de você". Para isso, o servidor guarda só a hora da última mensagem recebida de cada número, em cada conexão; nem o texto nem o conteúdo (pergunta 2).
4. Se o número está no cadastro da empresa, é celular com DDD e tem WhatsApp. Se não, vira "Precisa de você" com o motivo.
5. Se quem envia está ativo e conectado.
   - Saiu da empresa: "Precisa de você", para o Administrador da empresa da mensagem (pergunta 4).
   - Desconectado, ou a Evolution fora do ar: "Tentando de novo" a cada 5 minutos, por até 2 h. Depois vira "Precisa de você".
6. Limites: 20 s entre envios e 60 por hora para cada WhatsApp. Uma mensagem por conexão em cada passada do robô.
7. A marca "Enviando" é atômica: só um robô, ou o "Enviar agora", pega a mensagem. Presa em "Enviando" por mais de 10 minutos, vira "Precisa de você" e **nunca é reenviada sozinha**.

Enviada, a atividade é finalizada com "Enviada automaticamente às hh:mm pelo WhatsApp de [pessoa]" no histórico. O resto continua como hoje: entregue, lida, respondida e o atendimento no histórico do cliente.

## 4. O toque no aviso do celular (o que deu para fazer)

O aplicativo 2.3 só sabe abrir o sistema "no Cartão de Ponto". Abrir direto numa outra tela exigiria uma versão nova do aplicativo.
**Ficou assim, sem mexer no aplicativo:** o aviso vem pelo mesmo caminho do lembrete do ponto, e o sistema, ao abrir pelo toque, olha se a pessoa recebeu nos últimos 30 minutos um aviso de mensagem programada que ainda não abriu neste aparelho.
- Se recebeu, abre **direto na tela "Mensagens programadas", com a janela daquela mensagem**.
- Se não recebeu, abre o ponto, como sempre.
- O segundo toque vai ao ponto, porque aquele aviso já foi aberto.

Vale também no navegador do computador e do celular, onde o aviso chega pelo mesmo caminho do ponto.

## 5. Arquivos

| Arquivo | O que é | Quem aplica |
|---|---|---|
| `sistema-minas.html` | janela, tela, janela da mensagem, sino, ficha, toque no aviso | publicação normal (depois do "pode") |
| `supabase/whatsapp-programadas.sql` | tabelas `whatsapp_programadas` (situação, com trava por linha) e `whatsapp_recebidas` (só a hora); função do espelho na atividade; `disparar_mensagens_programadas()`; o agendamento de minuto em minuto está no fim do arquivo, como comentário | **Wagner** |
| `supabase/functions/whatsapp/index.ts` | operações da mensagem programada (`acao:"programada"`), o robô (`programadas_rodar`, com o segredo `x-segredo`) e a hora da última mensagem recebida | **Wagner** publica |
| `supabase/functions/lembrete-ponto/index.ts` | aceita, com a chave de serviço e `zap:true`, os avisos da mensagem programada; o caminho antigo do ponto não mudou | **Wagner** publica |

**Ordem sugerida para ligar:**
1. Aplicar o SQL.
2. Publicar o `lembrete-ponto`.
3. Publicar o `whatsapp`.
4. Publicar o sistema.
5. Por último, ligar o agendamento (`select cron.schedule('whatsapp-programadas', '* * * * *', 'select public.disparar_mensagens_programadas()');`).

Sem o agendamento, nada sai sozinho. Se o servidor ainda não tiver a função nova, o sistema mostra "o envio automático não foi ligado" e a mensagem fica como as de hoje, com 1 clique.

O código do sistema não grava a situação da mensagem; quem grava é só o servidor, e só a cópia na atividade. O código não altera dados já gravados.

## 6. Testes

- **Teste da função, com banco e Evolution de mentira** (`testes/medicao/teste-zap-programada.mjs`): **145 conferências, 0 erros.** Cobre:
  - horário, domingo e feriado, aviso das 20h e regra das 48 h;
  - programar e o robô enviar;
  - cliente que respondeu, número fora do cadastro e pessoa desligada;
  - "Tentando de novo" por 2 h;
  - **dois robôs ao mesmo tempo e robô junto com "Enviar agora"** (só um envio);
  - "Enviando" preso;
  - permissões e MF × WF;
  - desligar automático, cancelar, excluir e reprogramar;
  - mudança na agenda e mensagem antiga;
  - segredo do robô e a chave do `lembrete-ponto`;
  - a resposta do "Enviar agora" e a leitura da situação.
  - O teste antigo da conexão travada (`teste-zap-travada.mjs`) também roda contra a função nova: 0 erros.
- **Roteiro da tela** (`testes/roteiros/rot-fin-zapprog.js`, modo demonstração, servidor de mentira): **computador 0 erros, celular (390 px) 0 erros.**
  - 75 conferências: janela, aviso de desconectado, colega, recusa do servidor, tela, filtros, busca, outra empresa, situação do banco, botões por situação, antes e depois, sino, Administrador, recusa "já enviada", "Enviar agora", cancelar, reprogramar, excluir, quem não pode, mensagem antiga, ficha e toque no aviso.
- **Fotos** em `interno/prints-zapprog/` (computador `pc-*` e celular `cel-*`):
  1. janela desconectada;
  2. tela;
  3. Precisa de você;
  4. janela da mensagem que precisa de você;
  5. janela tentando de novo;
  6. sino;
  7. ficha.
- **Regressão completa, com limite de 15 min por roteiro:** resultado abaixo.

## 7. Regressão completa

- A rodada começou às 10:32 e terminou às 12:17, com 266 roteiros em dois lotes e limite de 15 min por roteiro. A regressão da aba Estoque, disparada às 10:35, rodou ao mesmo tempo. Ela não podia ser parada sem matar processo, e a regra agora é uma de cada vez.
- **258 passaram de primeira.** O roteiro da conexão travada, rodado à parte, deu 0 erros.
- Os 8 que falharam foram rodados de novo sozinhos, na versão final (v731 + esta mudança) e na v731 pura:

| Roteiro | 1ª rodada | Explicação | Rodado de novo, versão final |
|---|---|---|---|
| menu | 1 erro | conta as telas do menu: agora são 71 | roteiro atualizado para 71 → **0** |
| permflex | 1 erro | as telas de regra fixa ficam fora da conta; faltava `zapprog` | roteiro atualizado → **0** |
| endaprox, osend, vendas-geoexata | 14 / 9 / 60 | a rodada foi sobre a versão de antes da v731; esses roteiros já são da v731 | **0 / 0 / 0** |
| impressao | passou de 15 min | carga das duas regressões juntas | **0** |
| vendas-assinatura | "sem pedido de modelo" | tempo fixo de carga, com a máquina carregada | **0** e **0** (duas vezes) |
| comemora | 1 erro | "F virou o dia": já falhava igual na v729 e na v731 pura | 1 (antigo, não é desta mudança) |

- Também rodados sozinhos, sobre a versão final: vendas-zap, vendas-pedirzap, vendas-manual, vendas-telzap, vendas-zaptravada, pendentes, fin-zapprog (computador) e fin-zapprog no celular. **Todos com 0 erros.**
- Na versão final, a sintaxe dos 6 blocos está limpa, e não há id, função nem gancho `window.__xxxMF` repetidos além dos que a v731 já tinha.
