-- =====================================================================
--  PEGAR A REQUISIÇÃO NO ALMOXARIFADO  (27/11/2026, decisão do Wagner)
--  "Aceitar requisição" = "peguei no almoxarifado"
--  Versão 3 — com as duas correções que ele pediu depois de ler a v2,
--  mais o acerto do último recurso do est_pede_serie.
--
--  >>> O QUE AINDA NÃO ESTÁ NO BANCO (30/11/2026):
--        · est_reservado_encomenda (reescrita) — a reserva PARCIAL passa a
--          contar, e pedido cancelado, item cancelado, item que deixou de
--          ser encomenda e item entregue deixam de contar. É a mesma conta
--          do reservadoEncomendaLocal do sistema na v632; divergindo, o
--          aceite da requisição e a tela brigam (pendência 20).
--          Conferida pelo Oráculo em 30/11 e aplicada por ele, SÓ esta
--          função e com cópia de segurança, LOGO ANTES de a v632 ser
--          publicada — para as duas pontas começarem a contar igual no
--          mesmo momento. A cópia da definição anterior está logo acima da
--          função, em comentário, para rodar antes.
--
--  >>> JÁ APLICADO em 30/11 ~16:00, pelo Oráculo e com o sim dele
--      (pendência 19, resolvida): est_sem_prateleira e a recusa
--      "nao_e_de_prateleira" dentro da requisicao_pegar, iguais às que
--      estão aqui. Cópias: backup.requisicao_pegar_20261130 e
--      backup.saldo_almox_20261130.
--
--  JÁ APLICADO NO BANCO em 27/11. Depois disso entrou uma correção:
--    30/11 — est_pede_serie: os grupos do automático passaram a estar
--    ESCRITOS NA FUNÇÃO (Purificadores e Bebedouros) em vez de vir da
--    lista "grupos" do config/serie_regra, que estava trazendo grupos
--    inteiros por causa de um produto marcado "sim" e travou a
--    requisição de peças. Achada pelo Oráculo, liberada por ele e
--    aplicada no banco no mesmo dia; cópia da definição anterior em
--    backup.est_pede_serie_20261130. O arquivo abaixo já traz a função
--    corrigida — era preciso, senão rodá-lo de novo desfaria a correção.
--
--  As duas correções da v3:
--    1. NADA PELA METADE. Os "return" de recusa no meio da função NÃO
--       desfaziam o que já tinha sido gravado: o return termina a função
--       normalmente e a transação grava. Segunda série inválida e a
--       primeira já tinha ido para a caixinha, sem movimento nenhum.
--       Agora tudo o que grava fica dentro de um bloco com EXCEPTION, as
--       recusas são RAISE, e o bloco desfaz TUDO antes de devolver o
--       aviso para a tela.
--    2. O PEDIDO DA PRÓPRIA REQUISIÇÃO não é marcado "serieTrocar":
--       quem pega a série para a venda dele não pode marcar a própria
--       venda como precisando de outra série.
--
--  A REGRA, NAS PALAVRAS DELE
--    Nada é reservado para venda: quem pega primeiro leva. Quem vendeu e
--    não pegou fica com a venda pendente até chegar estoque. O histórico
--    de quem pegou — nome, dia e hora — é o que vale na contagem: faltou
--    peça na caixinha de quem aceitou, a responsabilidade é dele.
--
--  POR QUE ESTE ARQUIVO EXISTE
--    1. O SALDO TEM DE SER O FRESCO. Quem aceita está no celular dele,
--       com os dados que baixou quando entrou. E o adaptador não sabe
--       consultar movimento por produto (não existe where()), então não
--       há como ler o saldo de um produto sem uma função como esta.
--    2. DUAS PESSOAS AO MESMO TEMPO. Se as duas aceitarem a última peça,
--       as duas gravam e o almoxarifado fica NEGATIVO. Conferir na tela
--       não resolve: entre a conferida e a gravada cabe o outro aceite.
--       Aqui a conta e a gravação acontecem na MESMA transação, com o
--       produto travado: quem gravar primeiro leva.
--    3. O HISTÓRICO PRECISA SER VERDADEIRO. É ele que decide de quem é a
--       falta na contagem. Por isso NADA do que decide responsabilidade
--       vem da tela: o destino é o local da própria requisição e quem
--       pegou vem do LOGIN. Ver o bloco 3.
--
--  O QUE MUDOU DA v1 (os cinco pontos dele)
--    1. p_destino e p_por SAÍRAM. O destino sai da requisição, quem pegou
--       sai de meu_nome(). Quem chama tem de poder aceitar AQUELA
--       requisição, e ser da empresa dela. p_itens só vale para item que
--       existe e está aberto, com a quantidade limitada ao que falta.
--       Mesmo produto em duas linhas: o que levou se distribui em ordem.
--    2. Série: vale qualquer uma em estoque no almoxarifado. Bloqueadas:
--       fora do almoxarifado, de aparelho de cliente e reservada para
--       OUTRA requisição. Série que está num pedido NÃO bloqueia — quem
--       pega primeiro leva —, mas o pedido fica marcado "série precisa
--       ser trocada" e a série sai dele.
--    3. Produto que pede série não sai sem série, conferido no banco.
--    4. O que pode levar = saldo − reservado para encomenda.
--    5. O movimento usa o MESMO id na coluna e dentro do documento, e a
--       hora no mesmo formato que o sistema grava.
--
--  COMO RODAR
--    Supabase › SQL Editor › New query › cole tudo › Run.
--    A cópia de segurança do bloco 1 é feita antes de qualquer coisa.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. CÓPIA DE SEGURANÇA DO QUE EXISTE HOJE
-- ---------------------------------------------------------------------
create schema if not exists backup;

-- as requisições, como estão agora
create table if not exists backup.requisicoes_20261127 as
select * from public.docs where colecao = 'requisicoes';

-- as séries, como estão agora
create table if not exists backup.series_20261127 as
select * from public.docs where colecao = 'series';

-- e o saldo do almoxarifado de cada produto, por empresa, para comparar
-- depois: nenhum saldo pode mudar por causa deste arquivo
create table if not exists backup.saldo_almox_20261127 as
select loja,
       data->>'produtoId' as produto,
       sum(case when data->>'destino' = 'empresa' then coalesce((data->>'qtd')::numeric,0) else 0 end) -
       sum(case when data->>'origem'  = 'empresa' then coalesce((data->>'qtd')::numeric,0) else 0 end) as saldo
  from public.docs
 where colecao = 'movest'
 group by 1, 2;


-- ---------------------------------------------------------------------
-- 2. AS CONTAS, CADA UMA IGUAL À DO SISTEMA
-- ---------------------------------------------------------------------

-- O SALDO DE UM PRODUTO NUM ESTOQUE — a mesma conta do saldoEm: o que
-- entrou no local soma, o que saiu dele diminui.
create or replace function public.est_saldo(p_loja text, p_produto text, p_local text)
returns numeric language sql stable as $$
  select coalesce(sum(
           case when d.data->>'destino' = p_local then  coalesce((d.data->>'qtd')::numeric, 0) else 0 end
         + case when d.data->>'origem'  = p_local then -coalesce((d.data->>'qtd')::numeric, 0) else 0 end), 0)
    from public.docs d
   where d.colecao = 'movest'
     and d.loja = p_loja
     and d.data->>'produtoId' = p_produto;
$$;

comment on function public.est_saldo(text, text, text) is
  'O saldo de um produto num estoque, pela mesma conta do saldoEm do sistema. 27/11/2026.';

-- A SÉRIE COMPARADA EXATAMENTE COMO NO SISTEMA. O normSerie do HTML é
--   String(s||"").trim().toUpperCase()
-- e NADA mais: ele NÃO tira pontuação. Então aqui também não se tira, ou
-- "ABC-123" no banco nunca casaria com o que a tela gravou.
create or replace function public.est_serie_norm(p_serie text)
returns text language sql immutable as $$
  select upper(btrim(coalesce(p_serie,'')))
$$;

comment on function public.est_serie_norm(text) is
  'A série em maiúsculas e sem espaço nas pontas, igual ao normSerie do sistema. 27/11/2026.';

-- O LOCAL DA REQUISIÇÃO — o mesmo localDaReq: o campo local, se houver;
-- senão a caixinha do colaborador; senão o almoxarifado.
create or replace function public.est_local_req(p_req jsonb)
returns text language sql immutable as $$
  select case
           when coalesce(p_req->>'local','') <> ''       then p_req->>'local'
           when coalesce(p_req->>'colaborador','') <> '' then 'colab:' || (p_req->>'colaborador')
           else 'empresa'
         end;
$$;

comment on function public.est_local_req(jsonb) is
  'O estoque de destino da requisição, igual ao localDaReq do sistema. 27/11/2026.';

-- A FICHA DO COLABORADOR, da lista de usuários (config/usuarios). É dela
-- que saem ativo, empresa, "atende as duas" e os estoques marcados.
create or replace function public.est_usuario(p_nome text)
returns jsonb language sql stable as $$
  select u
    from public.docs d,
         lateral jsonb_array_elements(coalesce(d.data->'lista','[]'::jsonb)) u
   where d.colecao = 'config' and d.id = 'usuarios'
     and u->>'nome' = p_nome
   limit 1;
$$;

-- QUEM RESPONDE POR AQUELE ESTOQUE — o mesmo respondePeloEstoque:
-- o dono da própria caixinha sempre responde pela dele; nos outros vale
-- quem está MARCADO na ficha (estoques). Ninguém marcado naquele estoque:
-- vale quem é da função Almoxarifado, como no responsaveisPadrao.
create or replace function public.est_responde(p_nome text, p_local text)
returns boolean language plpgsql stable as $$
declare u jsonb; marcados int;
begin
  if coalesce(p_nome,'') = '' or coalesce(p_local,'') = '' then return false; end if;
  if p_local = 'colab:' || p_nome then return true; end if;

  u := public.est_usuario(p_nome);
  if u is null or coalesce(u->>'ativo','true') = 'false' then return false; end if;

  if coalesce(u->'estoques','[]'::jsonb) ? p_local then return true; end if;

  select count(*) into marcados
    from public.docs d,
         lateral jsonb_array_elements(coalesce(d.data->'lista','[]'::jsonb)) x
   where d.colecao = 'config' and d.id = 'usuarios'
     and coalesce(x->>'ativo','true') <> 'false'
     and coalesce(x->'estoques','[]'::jsonb) ? p_local;
  if marcados = 0 and coalesce(u->>'funcao','') ~* 'almoxarifado' then return true; end if;

  return false;
end
$$;

comment on function public.est_responde(text, text) is
  'Responde por aquele estoque? Igual ao respondePeloEstoque do sistema. 27/11/2026.';

-- PRODUTO QUE PEDE SÉRIE (item 3 dele), conferido AQUI DENTRO e nunca
-- pela tela de quem aceita.
--   · o cadastro do produto manda: serie = 'sim' pede sempre, 'nunca'
--     não pede nunca — é o mesmo começo do pedeSerieProduto;
--   · qualquer outro valor é AUTOMÁTICO, e aí vale a lista de grupos.
-- O DOCUMENTO config/serie_regra, gravado PELO SISTEMA (e nunca pela tela
-- de quem aceita), é quem manda. Ele traz duas coisas:
--   produtos: os ids que pedem série, gerados pela PRÓPRIA regra do
--             sistema (o pedeSerieProduto rodado produto por produto).
--             É a resposta exata: nada é reinterpretado aqui.
--
-- NO AUTOMÁTICO, OS GRUPOS SÃO SÓ PURIFICADORES E BEBEDOUROS — e estão
-- escritos AQUI DENTRO, não vêm do documento. Essa é a REGRA_GRUPO_SERIE
-- do sistema, os dois únicos grupos com serie:true.
--
-- POR QUÊ (correção de 30/11/2026, achada pelo Oráculo e liberada por ele,
-- aplicada no banco no mesmo dia; cópia da definição anterior em
-- backup.est_pede_serie_20261130):
--   a versão de 27/11 lia a lista "grupos" do documento. Só que o sistema
--   gravava ali os grupos dos produtos marcados — e um grupo entrava
--   inteiro se UM produto dele estivesse marcado "sim". Entraram "Centrais
--   Filtragem" e "Peças e acessórios", e o banco passou a exigir série de
--   TODAS as peças e TODAS as centrais: 75 de 78 peças e 11 de 11 centrais.
--   Requisição de peça travou das 10:30 até a correção. O cadastro "sim" e
--   a lista de ids continuam valendo, e é por eles que um produto fora de
--   Purificadores/Bebedouros pede série — um por um, nunca o grupo inteiro.
--   O sistema também foi corrigido para gravar em "grupos" só estes dois,
--   mas o banco NÃO depende mais disso: a lista do documento é ignorada.
create or replace function public.est_pede_serie(p_loja text, p_produto text)
returns boolean language plpgsql stable as $$
declare p jsonb; v text; regra jsonb; g text;
begin
  select data into p
    from public.docs
   where colecao = 'produtos' and id = p_produto
   limit 1;
  if p is null then return false; end if;

  -- o cadastro do produto manda, como no começo do pedeSerieProduto
  v := coalesce(p->>'serie','');
  if v = 'nunca' then return false; end if;
  if v = 'sim'   then return true;  end if;

  select data into regra
    from public.docs where colecao = 'config' and id = 'serie_regra' limit 1;

  -- a lista de ids: a resposta da própria regra do sistema
  if regra is not null and jsonb_typeof(regra->'produtos') = 'array'
     and (regra->'produtos') ? p_produto then
    return true;
  end if;

  -- CORREÇÃO 30/11 (Oráculo, liberada pelo Wagner): no automático, os grupos que pedem
  -- série são SÓ os da REGRA_GRUPO_SERIE do sistema (Purificadores e Bebedouros).
  -- A lista "grupos" do documento juntava grupos em que só ALGUNS produtos estão
  -- marcados "sim" (Centrais, Peças) e fazia o banco exigir série de todos eles.
  g := lower(btrim(coalesce(p->>'grupo','')));
  return g in ('purificadores','bebedouros');
end
$$;

comment on function public.est_pede_serie(text, text) is
  'O produto pede número de série? O cadastro manda; depois vale a lista de ids de config/serie_regra, que o sistema grava; no automático, só os grupos Purificadores e Bebedouros, escritos aqui dentro. 30/11/2026.';

-- RESERVADO PARA ENCOMENDA naquele estoque — a MESMA conta do
-- reservadoEncomendaLocal de hoje: só o item cuja mercadoria já CHEGOU
-- (enc.sit = 'chegou'), que ainda não foi entregue, no estoque pedido.
-- Pedido de ensaio não conta.
-- A RESERVA PARCIAL SEGURA DE VERDADE (30/11/2026, v632, decisão dele)
--
-- O QUE MUDOU, e por quê:
--   Até a v631 esta conta só somava o item com a situação 'chegou', isto é, a
--   encomenda que fechou INTEIRA. Chegando 3 de 5, o sistema gravava
--   qtdRes = 3 e NINGUÉM segurava essas 3: elas apareciam disponíveis e saíam
--   do almoxarifado na primeira requisição, levando a peça do cliente que já
--   pagou o sinal. Agora conta o qtdRes de TODA encomenda viva, fechada ou
--   parcial — exatamente o que o reservadoEncomendaLocal do sistema faz.
--   A conta das duas pontas tem de dar IGUAL: é por ela que o aceite da
--   requisição (requisicao_pegar, abaixo) decide quanto dá para levar, e é a
--   mesma que a tela mostra. Divergindo, a tela diz uma coisa e o banco faz
--   outra.
--
-- AS TRÊS PROTEÇÕES QUE ENTRARAM COM ELA (pedidas por ele em 30/11):
--   · pedido CANCELADO não segura peça nenhuma (status 'Cancelada' ou a marca
--     cancelado), nem item com a situação 'cancelado';
--   · item que DEIXOU DE SER encomenda (enc.on falso) não segura nada. Isso
--     é só o "Tirar de sob encomenda" da venda, que também zera o qtdRes.
--     O "ATENDER PELO ESTOQUE" **não** mexe no enc.on: o item continua sendo
--     encomenda (caminho B), só troca a origem — em vez da fábrica, a peça
--     vem do almoxarifado por uma requisição. Ele solta a reserva (qtdRes = 0)
--     no clique e, no "peguei", a reserva nasce na caixinha de quem vende
--     (enc.local = colab:Fulano, qtdRes = o que foi pego, sit = "chegou"
--     quando fecha). A entrega ao cliente é a de sempre, que baixa o estoque
--     e carimba o entregueEm — e é por ele que a conta para de segurar;
--   · entregue, retirado ou instalado (entregueEm) já saiu do estoque na
--     entrega, então não segura mais.
--   A loja entra em toda linha da conta: Minas Filtros e WF nunca se misturam.
--
-- Cópia da função anterior antes de aplicar:
--   create schema if not exists backup;
--   create or replace function backup.est_reservado_encomenda_20261130(
--     p_loja text, p_produto text, p_local text) returns numeric
--   language sql stable as $corpo$
--     select coalesce(sum(coalesce((i->'enc'->>'qtdRes')::numeric, 0)), 0)
--       from public.docs p,
--            lateral jsonb_array_elements(coalesce(p.data->'itens','[]'::jsonb)) i
--      where p.colecao = 'pedidos' and p.loja = p_loja
--        and coalesce(p.data->>'teste','') <> 'true'
--        and not exists(select 1 from public.docs c
--                        where c.colecao = 'clientes' and c.id = p.data->>'clienteId'
--                          and coalesce(c.data->>'teste','') = 'true')
--        and i->>'pid' = p_produto
--        and coalesce(i->'enc'->>'sit','aguardando') = 'chegou'
--        and coalesce(i->'enc'->>'local','') = p_local
--        and coalesce(i->'enc'->>'entregueEm','') = '';
--   $corpo$;
create or replace function public.est_reservado_encomenda(p_loja text, p_produto text, p_local text)
returns numeric language sql stable as $$
  select coalesce(sum(coalesce((i->'enc'->>'qtdRes')::numeric, 0)), 0)
    from public.docs p,
         lateral jsonb_array_elements(coalesce(p.data->'itens','[]'::jsonb)) i
   where p.colecao = 'pedidos'
     and p.loja = p_loja
     and coalesce(p.data->>'teste','') <> 'true'
     and not exists(select 1 from public.docs c
                     where c.colecao = 'clientes' and c.id = p.data->>'clienteId'
                       and coalesce(c.data->>'teste','') = 'true')
     -- pedido cancelado não segura peça (30/11)
     and coalesce(p.data->>'status','') <> 'Cancelada'
     and coalesce(p.data->>'cancelado','') <> 'true'
     and i->>'pid' = p_produto
     -- é encomenda viva? (enc.on, e a situação não é 'cancelado')
     and coalesce(i->'enc'->>'on','') = 'true'
     and coalesce(i->'enc'->>'sit','aguardando') <> 'cancelado'
     -- a reserva, inteira OU PARCIAL, naquele estoque
     and coalesce((i->'enc'->>'qtdRes')::numeric, 0) > 0
     and coalesce(i->'enc'->>'local','') = p_local
     and coalesce(i->'enc'->>'entregueEm','') = '';
$$;

comment on function public.est_reservado_encomenda(text, text, text) is
  'Quantas unidades estão separadas para encomenda naquele estoque, igual ao reservadoEncomendaLocal do sistema: a reserva INTEIRA e a PARCIAL, sem pedido cancelado, item cancelado, item que deixou de ser encomenda nem o que já foi entregue. 30/11/2026 (v632).';


-- O QUE NÃO É DE PRATELEIRA (30/11, decisão dele): plano e serviço são
-- LINHA DE VENDA, não peça. Eles saíram do seletor da janela de estoque no
-- sistema; aqui a porta do banco recusa do mesmo jeito, para não depender
-- da tela — é a mesma razão da est_pede_serie.
-- A regra é a MESMA do semPrateleira do sistema:
--   · grupo "Planos"                       -> plano
--   · grupo com "servi" ou "mão de obra"   -> serviço
--   · os códigos de sistema que não são peça
-- SUCATA e USADO-TROCA NÃO entram: o Purificador Sucata anda no estoque de
-- verdade, e tirá-lo daqui quebraria a troca.
create or replace function public.est_sem_prateleira(p_produto text)
returns boolean language plpgsql stable as $$
declare p jsonb; g text; c text;
begin
  select data into p from public.docs
   where colecao = 'produtos' and id = p_produto limit 1;
  if p is null then return false; end if;

  g := lower(btrim(coalesce(p->>'grupo','')));
  if g = 'planos' then return true; end if;
  if g ~ 'servi|m[ãa]o de obra' then return true; end if;

  c := upper(btrim(coalesce(p->>'cod','')));
  return c in ('PLANO-PI','PLANO-PII','SRV-ATEND','SRV-ORC','OS-CLIENTE');
end
$$;

comment on function public.est_sem_prateleira(text) is
  'Plano ou serviço? Não é peça de prateleira: não sai do almoxarifado por requisição. Igual ao semPrateleira do sistema. 30/11/2026.';


-- ---------------------------------------------------------------------
-- 3. PEGAR A REQUISIÇÃO
--
--    O QUE ENTRA (e o que NÃO entra mais)
--      p_loja    a empresa — conferida contra a da requisição e a de quem
--                está chamando.
--      p_req_id  a requisição.
--      p_itens   [{"pid":"...","qtd":2}] — SÓ é aceito o que existe na
--                requisição e está aberto, e a quantidade nunca passa do
--                que falta. Produto que não está na requisição é
--                IGNORADO, sem erro: a tela pode estar velha.
--      p_series  {"<pid>": ["serie1","serie2"]} — a caixa que a pessoa
--                pegou de verdade.
--      p_data    o dia, só para o carimbo.
--
--      NÃO EXISTEM MAIS p_destino nem p_por (correção 1 dele). O destino
--      é o local da PRÓPRIA requisição e quem pegou vem do LOGIN. Esta
--      função é "security definer" — roda com força total — e qualquer
--      um com login pode chamá-la direto, sem passar pela tela. Se o
--      destino ou o nome viessem de fora, bastaria chamar na mão para
--      mandar a peça à caixinha de outra pessoa, ou assinar o histórico
--      com o nome dela. E é o histórico que decide de quem é a falta na
--      contagem.
--
--    DEVOLVE
--      {"ok":true, "levou_algo":bool, "quem":"<nome>", "destino":"<local>",
--       "itens":[{"pid","pediu","levou","sobrou","saldo","encomenda"}],
--       "pedidos_trocar_serie":["<numero>"]}
--      ou {"erro":"<motivo>", "msg":"<o que dizer na tela>"}
-- ---------------------------------------------------------------------
create or replace function public.requisicao_pegar(
  p_loja     text,
  p_req_id   text,
  p_itens    jsonb,
  p_data     text default '',
  p_series   jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  quem     text;
  u        jsonb;
  req      jsonb;
  req_loja text;
  destino  text;
  item     jsonb;
  pid      text;
  quer     numeric;
  aberto   numeric;
  tem      numeric;
  reserva  numeric;
  leva     numeric;
  saida    jsonb := '[]'::jsonb;
  levou_algo boolean := false;
  novos    jsonb;
  it       jsonb;
  resta    numeric;
  nesta    numeric;
  serie    text;
  sdoc     jsonb;
  sid      text;
  n_ser    int;
  trocar   jsonb := '[]'::jsonb;
  ped      record;
  agora    text;
  hoje     text;
  carimbo  text;
  movid    text;
  e_cod    text;
  e_msg    text;
  e_det    text;
begin
  ------------------------------------------------------------------
  -- quem está chamando (do LOGIN, nunca de parâmetro)
  ------------------------------------------------------------------
  quem := public.meu_nome();
  if coalesce(quem,'') = '' then
    return jsonb_build_object('erro', 'sem_perfil',
      'msg', 'Sem perfil ativo: só um colaborador com login pega no almoxarifado.');
  end if;

  if coalesce(p_loja,'') = '' or coalesce(p_req_id,'') = '' then
    return jsonb_build_object('erro', 'faltam_dados');
  end if;

  -- a empresa tem de ser a dele (ou ele responder pelas duas)
  u := public.est_usuario(quem);
  if u is null or coalesce(u->>'ativo','true') = 'false' then
    return jsonb_build_object('erro', 'sem_perfil',
      'msg', 'Colaborador inativo ou fora da lista de usuários.');
  end if;
  if coalesce(u->>'loja','') <> p_loja and coalesce(u->>'ambas','false') <> 'true' then
    return jsonb_build_object('erro', 'outra_empresa',
      'msg', 'Esta requisição é de outra empresa.');
  end if;

  ------------------------------------------------------------------
  -- a requisição
  ------------------------------------------------------------------
  select data, loja into req, req_loja
    from public.docs
   where colecao = 'requisicoes' and id = p_req_id
   for update;

  if req is null then
    return jsonb_build_object('erro', 'nao_existe');
  end if;
  if req_loja is distinct from p_loja then
    return jsonb_build_object('erro', 'outra_empresa');
  end if;
  if coalesce(req->>'tipo','') <> 'requisicao' then
    return jsonb_build_object('erro', 'nao_e_requisicao');
  end if;
  -- "separada" é requisição antiga: conta como pendente (a etapa acabou)
  if coalesce(req->>'status','') not in ('pendente','separada') then
    return jsonb_build_object('erro', 'ja', 'status', req->>'status');
  end if;

  destino := public.est_local_req(req);
  if destino = 'empresa' then
    return jsonb_build_object('erro', 'destino_invalido',
      'msg', 'O almoxarifado não requisita de si mesmo.');
  end if;

  -- SÓ QUEM PODE ACEITAR AQUELA requisição: o dono dela, ou quem responde
  -- pelo Estoque da Loja de destino
  if not public.est_responde(quem, destino) then
    return jsonb_build_object('erro', 'nao_e_seu',
      'msg', 'Só quem responde por esse estoque pega a requisição.');
  end if;

  agora   := to_char(now() at time zone 'America/Sao_Paulo', 'YYYY-MM-DD HH24:MI');
  hoje    := coalesce(nullif(p_data,''), to_char(now() at time zone 'America/Sao_Paulo', 'YYYY-MM-DD'));
  -- a hora no MESMO formato que o sistema grava no movimento (toISOString)
  carimbo := to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');

  ------------------------------------------------------------------
  -- DAQUI PARA BAIXO TUDO O QUE GRAVA FICA DENTRO DE UM BLOCO SÓ.
  -- Correção dele (27/11): um "return" no meio NÃO desfazia nada — o
  -- return termina a função normalmente e a transação grava o que já
  -- tinha sido feito. Bastava a segunda série ser inválida para a
  -- primeira ficar na caixinha de alguém sem movimento nenhum, ou o
  -- segundo produto falhar depois de o primeiro já ter saído.
  -- Um bloco com EXCEPTION é um ponto de retorno do Postgres: dando
  -- qualquer problema aqui dentro, TUDO o que foi gravado no bloco é
  -- desfeito, e só então o aviso vai para a tela. Por isso as recusas
  -- aqui dentro são RAISE, e não return.
  ------------------------------------------------------------------
  begin

  for item in select * from jsonb_array_elements(coalesce(p_itens,'[]'::jsonb)) loop
    pid  := item->>'pid';
    quer := coalesce((item->>'qtd')::numeric, 0);
    if coalesce(pid,'') = '' or quer <= 0 then continue; end if;

    -- O QUE ESTÁ ABERTO NA REQUISIÇÃO para este produto. Produto que não
    -- está nela dá 0 e é ignorado; pedir mais do que falta não adianta.
    select coalesce(sum(coalesce((x->>'atendida')::numeric, (x->>'qtd')::numeric, 0)), 0)
      into aberto
      from jsonb_array_elements(coalesce(req->'itens','[]'::jsonb)) x
     where x->>'pid' = pid
       and coalesce((x->>'recebido')::boolean, false) = false;
    if aberto <= 0 then continue; end if;
    if quer > aberto then quer := aberto; end if;

    -- A TRAVA: daqui até o fim da transação mais ninguém mexe no saldo
    -- deste produto nesta empresa. É isto que faz "quem gravar primeiro
    -- leva" valer de verdade, e não só na tela.
    perform pg_advisory_xact_lock(hashtext(p_loja || '|' || pid || '|empresa'));

    tem     := public.est_saldo(p_loja, pid, 'empresa');
    reserva := public.est_reservado_encomenda(p_loja, pid, 'empresa');
    leva    := least(quer, greatest(tem - reserva, 0));

    -- PLANO E SERVIÇO NÃO SAEM POR REQUISIÇÃO (30/11): recusa aqui dentro,
    -- e o bloco desfaz o que já tiver sido feito nos itens anteriores.
    if public.est_sem_prateleira(pid) then
      raise exception using errcode='P0001', message='recusa',
        detail=(jsonb_build_object('erro','nao_e_de_prateleira','pid',pid,
          'msg','Plano e serviço não saem do almoxarifado: eles não têm estoque.'))::text;
    end if;

    -- PRODUTO QUE PEDE SÉRIE não sai sem série, mesmo que a tela não mande
    if leva > 0 and public.est_pede_serie(p_loja, pid) then
      if coalesce(jsonb_array_length(coalesce(p_series->pid,'[]'::jsonb)), 0) < leva then
        raise exception using errcode='P0001', message='recusa',
          detail=(jsonb_build_object('erro','falta_serie','pid',pid,'precisa',leva,
            'msg','Este produto precisa do número de série da caixa que você pegou.'))::text;
      end if;
    end if;

    if leva > 0 then
      -- AS SÉRIES, uma por uma, ANTES do movimento: qualquer problema
      -- derruba a transação inteira e nada fica pela metade.
      if p_series ? pid then
        n_ser := 0;
        for serie in select * from jsonb_array_elements_text(p_series->pid) loop
          exit when n_ser >= leva;

          select id, data into sid, sdoc
            from public.docs
           where colecao = 'series'
             and loja = p_loja
             and data->>'produtoId' = pid
             and data->>'serieNorm' = public.est_serie_norm(serie)
           limit 1
           for update;

          if sdoc is null then
            raise exception using errcode='P0001', message='recusa',
              detail=(jsonb_build_object('erro','serie_nao_existe','serie',serie,
                'msg','Esta série não está cadastrada.'))::text;
          end if;
          -- fora do almoxarifado: não é dele para levar
          if coalesce(sdoc->>'local','') <> 'empresa' or coalesce(sdoc->>'situacao','') <> 'estoque' then
            raise exception using errcode='P0001', message='recusa',
              detail=(jsonb_build_object('erro','serie_fora','serie',serie,
                'msg','Esta série não está no almoxarifado.'))::text;
          end if;
          -- aparelho de cliente: nunca
          if exists(select 1 from public.docs e
                     where e.colecao = 'equipamentos' and e.loja = p_loja
                       and coalesce(e.data->>'ativo','true') <> 'false'
                       and public.est_serie_norm(e.data->>'serie') = public.est_serie_norm(serie)) then
            raise exception using errcode='P0001', message='recusa',
              detail=(jsonb_build_object('erro','serie_de_cliente','serie',serie,
                'msg','Esta série é de um aparelho que já está com cliente.'))::text;
          end if;
          -- reservada para OUTRA requisição: a marca dela não se apaga
          if sdoc ? 'reservada'
             and coalesce(sdoc->'reservada'->>'reqId','') <> ''
             and coalesce(sdoc->'reservada'->>'reqId','') <> p_req_id then
            raise exception using errcode='P0001', message='recusa',
              detail=(jsonb_build_object('erro','serie_de_outra_req','serie',serie,
                'msg','Esta série está reservada para outra requisição.'))::text;
          end if;

          -- EM PEDIDO NÃO BLOQUEIA (regra dele: quem pega primeiro leva).
          -- O pedido dono dela fica marcado "série precisa ser trocada" e
          -- a série sai dele: a mesma série nunca pode estar em dois
          -- lugares.
          -- O PEDIDO DA PRÓPRIA REQUISIÇÃO FICA DE FORA (correção dele):
          -- quem está pegando a série JUSTAMENTE para a venda dele não
          -- pode marcar a própria venda como "precisa trocar a série".
          for ped in
            select d.id as did, d.data as dd, x.ix as ix
              from public.docs d,
                   lateral jsonb_array_elements(coalesce(d.data->'itens','[]'::jsonb))
                        with ordinality x(itm, ix)
             where d.colecao = 'pedidos'
               and d.loja = p_loja
               and coalesce(d.data->>'status','') <> 'Cancelada'
               and coalesce(d.data->>'cancelado','') <> 'true'
               and d.id <> coalesce(req->>'pedidoId','')
               and public.est_serie_norm(x.itm->>'serie') = public.est_serie_norm(serie)
             for update of d
          loop
            -- o UPDATE usa o `data` DA LINHA, não o retrato lido no laço:
            -- duas séries do mesmo pedido na mesma chamada fariam o
            -- segundo update gravar por cima do primeiro e devolver a
            -- série que já tinha saído.
            update public.docs
               set data = data
                     || jsonb_build_object(
                          'itens', (select coalesce(jsonb_agg(
                                      case when o = ped.ix
                                        then (y - 'serie') || jsonb_build_object(
                                               'serieTrocar', true,
                                               'serieAntiga', y->>'serie')
                                        else y end order by o), '[]'::jsonb)
                                    from jsonb_array_elements(public.docs.data->'itens')
                                         with ordinality z(y, o)),
                          'serieTrocar', true,
                          'historico', coalesce(data->'historico','[]'::jsonb) ||
                            jsonb_build_array(jsonb_build_object(
                              'quando', hoje, 'por', quem,
                              'texto', 'A série ' || serie || ' foi pega no almoxarifado por ' ||
                                       quem || ' — este pedido precisa de outra série'))),
                   atualizado_em = now()
             where colecao = 'pedidos' and id = ped.did;
            trocar := trocar || jsonb_build_array(coalesce(ped.dd->>'numero', ped.did));
          end loop;

          -- e a série passa para o estoque de quem pegou
          update public.docs
             set data = (sdoc - 'reservada') || jsonb_build_object(
                   'local',    destino,
                   'situacao', 'estoque',
                   'em',       carimbo,
                   'por',      quem,
                   'historico', coalesce(sdoc->'historico','[]'::jsonb) ||
                     jsonb_build_array(jsonb_build_object(
                       'quando', hoje, 'por', quem,
                       'texto',  'Pego no almoxarifado pela requisição'))),
                 atualizado_em = now()
           where colecao = 'series' and id = sid;
          n_ser := n_ser + 1;
        end loop;

        if public.est_pede_serie(p_loja, pid) and n_ser < leva then
          raise exception using errcode='P0001', message='recusa',
            detail=(jsonb_build_object('erro','falta_serie','pid',pid,'precisa',leva,'deu',n_ser,
              'msg','Não deu para levar todas as séries pedidas.'))::text;
        end if;
      end if;

      -- O MOVIMENTO: o MESMO id na coluna e dentro do documento
      movid := public.evt_uid();
      insert into public.docs(colecao, id, loja, data)
      values ('movest', movid, p_loja,
              jsonb_build_object(
                'id',        movid,
                'loja',      p_loja,
                'produtoId', pid,
                'qtd',       leva,
                'origem',    'empresa',
                'destino',   destino,
                'doc',       'Requisição',
                'obs',       coalesce(req->>'obs',''),
                'centroId',  '',
                'data',      hoje,
                'por',       quem,
                'em',        carimbo));
      levou_algo := true;
    end if;

    saida := saida || jsonb_build_array(jsonb_build_object(
      'pid', pid, 'pediu', quer, 'levou', leva,
      'sobrou', greatest(tem - reserva, 0) - leva,
      'saldo', tem, 'encomenda', reserva));
  end loop;

  ------------------------------------------------------------------
  -- os itens da requisição. MESMO PRODUTO EM MAIS DE UMA LINHA: o que
  -- levou se distribui pelas linhas em ordem, sem contar duas vezes.
  ------------------------------------------------------------------
  novos := '[]'::jsonb;
  for it in select * from jsonb_array_elements(coalesce(req->'itens','[]'::jsonb)) loop
    if coalesce((it->>'recebido')::boolean,false) then
      novos := novos || jsonb_build_array(it);
      continue;
    end if;

    select coalesce((select (x->>'levou')::numeric from jsonb_array_elements(saida) x
                      where x->>'pid' = it->>'pid'), 0) into resta;
    -- menos o que já foi dado às linhas anteriores deste mesmo produto
    select resta - coalesce(sum(coalesce((y->>'pegouAgora')::numeric,0)), 0) into resta
      from jsonb_array_elements(novos) y
     where y->>'pid' = it->>'pid';

    quer  := coalesce((it->>'atendida')::numeric, (it->>'qtd')::numeric, 0);
    nesta := least(greatest(coalesce(resta,0), 0), quer);

    if nesta <= 0 then
      novos := novos || jsonb_build_array(it);
    elsif nesta >= quer then
      novos := novos || jsonb_build_array(it || jsonb_build_object(
        'recebido', true, 'recebidoEm', hoje, 'recebidoPor', quem,
        'atendida', quer, 'pegouAgora', nesta));
    else
      novos := novos || jsonb_build_array(it || jsonb_build_object(
        'qtd', quer - nesta, 'atendida', quer - nesta,
        'pegouAntes', coalesce((it->>'pegouAntes')::numeric,0) + nesta,
        'pegouAgora', nesta));
    end if;
  end loop;

  -- o campo de conta some do que vai ficar gravado
  select coalesce(jsonb_agg(y - 'pegouAgora' order by o), '[]'::jsonb) into novos
    from jsonb_array_elements(novos) with ordinality z(y, o);

  req := req || jsonb_build_object('itens', novos);

  -- a requisição fecha quando não sobrou item aberto
  if not exists(select 1 from jsonb_array_elements(novos) y
                 where not coalesce((y->>'recebido')::boolean,false)) then
    req := req || jsonb_build_object(
      'status','concluida','recebidaPor',quem,
      'recebidaEm', hoje, 'recebidaQuando', carimbo);
  end if;

  -- O HISTÓRICO: nome, dia e hora de quem pegou. É ele que vale na contagem.
  req := req || jsonb_build_object('historico',
    coalesce(req->'historico','[]'::jsonb) || jsonb_build_array(jsonb_build_object(
      'quando', agora, 'por', quem,
      'texto', case when levou_algo
                    then 'Pegou no almoxarifado'
                    else 'Tentou pegar: o almoxarifado não tinha' end)));

  if levou_algo then
    update public.docs
       set data = req, atualizado_em = now()
     where colecao = 'requisicoes' and id = p_req_id;
  end if;

  exception when others then
    -- TUDO O QUE FOI GRAVADO AQUI DENTRO JÁ FOI DESFEITO pelo Postgres
    -- quando entrou neste exception: série, pedido marcado, movimento e
    -- requisição voltam a ser o que eram. Só então o aviso vai à tela.
    get stacked diagnostics e_cod = returned_sqlstate,
                            e_msg = message_text,
                            e_det = pg_exception_detail;
    if e_cod = 'P0001' and e_msg = 'recusa' and coalesce(e_det,'') <> '' then
      return e_det::jsonb;      -- recusa nossa, com o texto para a pessoa
    end if;
    -- qualquer outro problema (banco, escrita, erro de programação): nada
    -- ficou gravado, e a tela recebe o motivo em vez de um erro cru
    return jsonb_build_object('erro','falhou','msg',e_msg,'codigo',e_cod);
  end;

  return jsonb_build_object('ok', true, 'levou_algo', levou_algo,
    'quem', quem, 'destino', destino, 'itens', saida,
    'pedidos_trocar_serie', trocar);
end
$$;

comment on function public.requisicao_pegar(text, text, jsonb, text, jsonb) is
  'Aceitar requisição = pegar no almoxarifado. Destino e quem pegou saem da requisição e do login, nunca da tela. Confere o saldo fresco e grava na mesma transação, com o produto travado. Nunca deixa o almoxarifado negativo. 27/11/2026.';


-- ---------------------------------------------------------------------
-- 4. PERMISSÕES
--    Só quem tem login. A página pública do evento não tem nada com isto.
-- ---------------------------------------------------------------------
revoke all on function public.est_saldo(text, text, text)                        from public, anon;
revoke all on function public.est_serie_norm(text)                               from public, anon;
revoke all on function public.est_local_req(jsonb)                               from public, anon;
revoke all on function public.est_usuario(text)                                  from public, anon, authenticated;
revoke all on function public.est_responde(text, text)                           from public, anon;
revoke all on function public.est_pede_serie(text, text)                         from public, anon;
revoke all on function public.est_sem_prateleira(text)                           from public, anon;
revoke all on function public.est_reservado_encomenda(text, text, text)          from public, anon;
revoke all on function public.requisicao_pegar(text, text, jsonb, text, jsonb)   from public, anon;

grant execute on function public.est_saldo(text, text, text)                      to authenticated;
grant execute on function public.est_serie_norm(text)                             to authenticated;
grant execute on function public.est_local_req(jsonb)                             to authenticated;
grant execute on function public.est_pede_serie(text, text)                       to authenticated;
grant execute on function public.est_sem_prateleira(text)                         to authenticated;
grant execute on function public.est_reservado_encomenda(text, text, text)        to authenticated;
grant execute on function public.requisicao_pegar(text, text, jsonb, text, jsonb) to authenticated;
-- est_usuario devolve a ficha inteira do colaborador: fica só para as
-- funções deste arquivo, por dentro.
-- est_responde fica fechada pelo mesmo motivo: ela usa a est_usuario.


-- ---------------------------------------------------------------------
-- 5. CONFERÊNCIAS DEPOIS DE RODAR
-- ---------------------------------------------------------------------
-- a) quem não tem login NÃO ganhou função nenhuma (tem de voltar VAZIA):
-- select p.proname
--   from pg_proc p join pg_namespace n on n.oid = p.pronamespace
--  where n.nspname = 'public'
--    and p.proname in ('est_saldo','est_serie_norm','est_local_req','est_usuario',
--                      'est_responde','est_pede_serie','est_reservado_encomenda','requisicao_pegar')
--    and has_function_privilege('anon', p.oid, 'execute');
--
-- b) o saldo do banco bate com o guardado antes de tudo (VAZIA):
-- select b.loja, b.produto, b.saldo as antes,
--        public.est_saldo(b.loja, b.produto, 'empresa') as agora
--   from backup.saldo_almox_20261127 b
--  where b.saldo is distinct from public.est_saldo(b.loja, b.produto, 'empresa');
--
-- c) nenhum produto negativo no almoxarifado (VAZIA):
-- select loja, produto from backup.saldo_almox_20261127
--  where public.est_saldo(loja, produto, 'empresa') < 0;
--
-- d) ITEM OU QUANTIDADE QUE NÃO SÃO DA REQUISIÇÃO: destino não existe
--    mais como parâmetro (sai da requisição), e item de fora é ignorado.
--    Troque <req> por uma requisição aberta de ensaio:
-- select public.requisicao_pegar('mf','<req>',
--          '[{"pid":"nao-existe-este-produto","qtd":99}]'::jsonb);
--    -> levou_algo = false e itens = []
--    E pedindo mais do que falta, leva só o que falta:
-- select public.requisicao_pegar('mf','<req>','[{"pid":"<pid da req>","qtd":9999}]'::jsonb);
--
-- e) CHAMAR COMO QUEM NÃO É DONO: entre com OUTRO login e repita a
--    chamada -> tem de voltar erro "nao_e_seu". Sem login nenhum ->
--    "sem_perfil".
--
-- f) SÉRIE FORA DO ALMOXARIFADO ou de aparelho de cliente -> erro
--    "serie_fora" / "serie_de_cliente", e NADA é gravado:
-- select public.requisicao_pegar('mf','<req>','[{"pid":"<pid>","qtd":1}]'::jsonb,'',
--          '{"<pid>":["<uma serie que esta com cliente>"]}'::jsonb);
--
-- g) SÉRIE QUE ESTÁ EM PEDIDO: leva, e o pedido fica marcado. Depois:
-- select data->>'numero' as pedido, data->>'serieTrocar' as precisa_trocar
--   from public.docs where colecao='pedidos' and data->>'serieTrocar'='true';
--
-- h) PRODUTO COM SÉRIE, SEM SÉRIE -> erro "falta_serie" e nada gravado:
-- select public.requisicao_pegar('mf','<req de purificador>','[{"pid":"<pid>","qtd":1}]'::jsonb);
--
-- l) O DOCUMENTO DA REGRA DE SÉRIE existe e bate com o sistema (confira
--    DEPOIS de publicar a versão que o grava):
-- select jsonb_array_length(data->'produtos') as produtos,
--        data->'grupos' as grupos, data->>'em' as gravado_em
--   from public.docs where colecao = 'config' and id = 'serie_regra';
--    E o teste de ponta a ponta, num purificador e num produto comum:
-- select p.id, p.data->>'cod' as codigo, p.data->>'grupo' as grupo,
--        public.est_pede_serie(p.loja, p.id) as pede_serie
--   from public.docs p
--  where p.colecao = 'produtos'
--    and lower(coalesce(p.data->>'grupo','')) in ('purificadores','bebedouros','refis')
--  order by 3, 2 limit 20;
--
-- m) PLANO E SERVIÇO NÃO SAEM POR REQUISIÇÃO (30/11). A conta dos que o
--    banco considera fora da prateleira tem de bater com a do sistema:
-- select case when lower(coalesce(data->>'grupo','')) = 'planos' then 'plano'
--             when lower(coalesce(data->>'grupo','')) ~ 'servi|m[ãa]o de obra' then 'servico'
--             else 'outro' end as tipo,
--        count(*) filter (where public.est_sem_prateleira(id)) as o_banco_recusa,
--        count(*) as total
--   from public.docs where colecao='produtos' group by 1 order by 1;
--    -> plano e servico: recusados = total; outro: recusados = 0 (menos os
--       códigos de sistema que não são peça)
--    E a chamada com um plano tem de voltar erro, sem gravar nada:
-- select public.requisicao_pegar('mf','<req de ensaio>','[{"pid":"<id de um plano>","qtd":1}]'::jsonb);
--
-- j) NADA PELA METADE (correção dele). Requisição com DOIS produtos, o
--    segundo com série inválida: a chamada tem de recusar e NADA pode
--    mudar — nem série, nem pedido, nem movimento, nem a requisição.
--    Antes de chamar, guarde o retrato:
-- create temp table antes_j as
-- select (select count(*) from public.docs where colecao='movest')                       as movs,
--        (select count(*) from public.docs where colecao='series' and data->>'local'<>'empresa') as fora,
--        (select count(*) from public.docs where colecao='pedidos' and data->>'serieTrocar'='true') as marcados,
--        (select data::text from public.docs where colecao='requisicoes' and id='<req>')  as req;
--    A chamada, com a segunda série de propósito errada:
-- select public.requisicao_pegar('mf','<req>',
--          '[{"pid":"<pid1>","qtd":1},{"pid":"<pid2 com serie>","qtd":1}]'::jsonb,'',
--          '{"<pid2 com serie>":["SERIE-QUE-NAO-EXISTE"]}'::jsonb);
--    -> tem de voltar erro. E esta consulta tem de voltar VAZIA:
-- select * from antes_j a
--  where a.movs     is distinct from (select count(*) from public.docs where colecao='movest')
--     or a.fora     is distinct from (select count(*) from public.docs where colecao='series' and data->>'local'<>'empresa')
--     or a.marcados is distinct from (select count(*) from public.docs where colecao='pedidos' and data->>'serieTrocar'='true')
--     or a.req      is distinct from (select data::text from public.docs where colecao='requisicoes' and id='<req>');
--
-- k) O PEDIDO DA PRÓPRIA REQUISIÇÃO não é marcado (correção dele). Numa
--    requisição que nasceu de uma venda (pedidoId preenchido), pegando a
--    série que está nesse mesmo pedido:
-- select public.requisicao_pegar('mf','<req com pedidoId>','[{"pid":"<pid>","qtd":1}]'::jsonb,'',
--          '{"<pid>":["<a serie que esta naquele pedido>"]}'::jsonb);
--    -> leva, e "pedidos_trocar_serie" tem de voltar VAZIO. E o pedido
--       dela não pode ter ficado marcado:
-- select data->>'numero', data->>'serieTrocar'
--   from public.docs where colecao='pedidos'
--    and id = (select data->>'pedidoId' from public.docs where colecao='requisicoes' and id='<req com pedidoId>');
--    -> serieTrocar tem de vir vazio
--
-- i) ENCOMENDA: com nota de entrada não é levada; sem nota não reserva:
-- select public.est_reservado_encomenda('mf','<pid>','empresa') as reservado;
--    -> encomenda ainda esperando a fábrica: 0
--    -> encomenda que a nota completou: a quantidade dela
--    E o aceite não leva o que está reservado:
-- select public.requisicao_pegar('mf','<req>','[{"pid":"<pid com encomenda>","qtd":99}]'::jsonb);
--    -> "levou" nunca passa de saldo − encomenda


-- =====================================================================
--  COMO VOLTAR ATRÁS  (rode só se precisar desfazer)
-- =====================================================================
-- drop function if exists public.requisicao_pegar(text, text, jsonb, text, jsonb);
-- drop function if exists public.est_reservado_encomenda(text, text, text);
-- drop function if exists public.est_sem_prateleira(text);
-- drop function if exists public.est_pede_serie(text, text);
-- drop function if exists public.est_responde(text, text);
-- drop function if exists public.est_usuario(text);
-- drop function if exists public.est_local_req(jsonb);
-- drop function if exists public.est_serie_norm(text);
-- drop function if exists public.est_saldo(text, text, text);
-- -- os movimentos, as requisições e as séries já gravados ficam: nada é
-- -- apagado por este arquivo nem pelo desfazer. Como estavam antes de
-- -- tudo: backup.requisicoes_20261127 e backup.series_20261127.
