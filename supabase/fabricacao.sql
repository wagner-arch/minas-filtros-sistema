-- =====================================================================
--  ABA FABRICAÇÃO — ESTRUTURA (FASE 1)
--  Fabricação de seminovo (OF) e Montagem (OM)
--  Escrito em 17/12/2026 para o Oráculo conferir e aplicar.
--
--  >>> APLICADO NO BANCO PELO ORÁCULO EM 18/12/2026. <<<
--  Ele aplicou só a ESTRUTURA (as seções 1 a 5), sem as conferências
--  do fim, que são de leitura e se rodam à mão quando se quiser; os
--  cadastros foram pelo SQL_para_rodar_manual_fabricacao.sql, à parte,
--  com as cópias de segurança. Conferido por ele na aplicação: a trava
--  do clique duplo com a RLS ligada e sem gravação direta por login, a
--  numeração antiga igual e nenhum número de fabricação ou montagem
--  gasto, o search_path das duas funções de numeração mantido, e as
--  permissões sem nenhum NULO, verdadeiro só para Administrador,
--  Gerente e almoxarifado, nas duas empresas.
--  Daqui para a frente, MUDANÇA NESTE ARQUIVO É MUDANÇA NO BANCO: não
--  se reescreve o que já está lá dentro: escreve-se um arquivo novo de
--  migração, para ele conferir e aplicar do mesmo jeito.
--
--  CONFERIDO PELO ORÁCULO EM 18/12/2026, com TRÊS correções feitas
--  antes de ele aplicar:
--    1. quem é quem passou a ler o PERFIL da ficha, como o sistema, e
--       não o cargo escrito à mão (que é só descritivo); o temPerm
--       ganhou a trava do Administrador, na ordem certa — seção 3.
--       Conferindo esse ponto contra o banco apareceu mais uma coisa,
--       que vai corrigida junto: config/funcoes é de CADA EMPRESA
--       ('funcoes' e 'wf:funcoes'), e as funções liam só a primeira —
--       na WF a permissão sairia com a lista da outra empresa;
--    2. as duas funções da numeração voltaram a levar o
--       "set search_path = public, pg_temp" que as de hoje têm, para
--       o create or replace não apagar essa proteção — seção 2;
--    3. a trava do clique duplo deixou de ter execute para
--       "authenticated" e a fab_fechar_operacao passou a conferir
--       chave, empresa e operação já concluída — seção 5.
--  As provas de cada uma estão nas conferências (e2) e (e3) do fim.
--
--  SEGUNDA CONFERÊNCIA DO ORÁCULO, 18/12/2026 — QUARTA CORREÇÃO
--  (também feita antes de ele aplicar):
--    4. NENHUMA RESPOSTA DE PERMISSÃO PODE SAIR NULA. A
--       fab_substituto_almox era "select coalesce(...) from docs ...
--       limit 1": sem nenhuma linha — e hoje NÃO existe
--       config/substituto_almox nem config/wf:substituto_almox no
--       banco — ela não devolvia '' e sim NULO. Daí a fab_eh_almox
--       saía NULO para quem não é do almoxarifado (verdadeiro OU
--       nulo = nulo) e a fab_pode_almoxarifado também. Num
--       "if not public.fab_pode_almoxarifado(...) then recusa" o NULO
--       NÃO entra no if (not nulo = nulo): a recusa seria PULADA e
--       qualquer pessoa faria as ações do almoxarifado nas funções de
--       botão das fases seguintes. Agora a fab_substituto_almox
--       devolve sempre texto, as cinco funções de permissão devolvem
--       sempre verdadeiro ou falso e as quatro de texto devolvem
--       sempre texto. A prova está na conferência (e4) do fim.
--       Junto com ela ficou escrita, na seção 5 e no
--       interno/regras-fabricacao.md, a REGRA DAS FASES SEGUINTES:
--       toda checagem de permissão dentro de função de botão se
--       escreve como
--         if coalesce(public.fab_pode_xxx(...), false) is not true
--           then <recusa>
--       para NULO nunca liberar nada — nem que uma função futura
--       volte a escorregar.
--  >>> NENHUMA LINHA DE TABELA EXISTENTE É INSERIDA, ALTERADA, <<<
--  >>> DESATIVADA OU APAGADA POR ESTE ARQUIVO. <<<
--
--  Os motivos da fabricação (o único CADASTRO desta fase) NÃO estão
--  aqui: estão em supabase/SQL_para_rodar_manual_fabricacao.sql, para
--  serem rodados à mão, depois da cópia de segurança, como ele pediu
--  (regra 0.2 do comando). Nenhuma migração os insere sozinha.
--
--  ---------------------------------------------------------------
--  AS QUATRO DECISÕES DELE (17/12), que mandam neste arquivo
--  ---------------------------------------------------------------
--  1. Os dados da Fabricação ficam em COLEÇÕES de public.docs, como o
--     resto do sistema. Nada de 15 tabelas novas. A ÚNICA tabela
--     própria é a da trava contra clique duplo.
--  2. A sucata continua sendo identificada pela coleção 'usados', que
--     já existe. Não nasce uma segunda coleção para o mesmo aparelho.
--  3. A tela Recuperações, quando a Fabricação entrar no ar, fica só
--     para CONSULTA do histórico: toda transformação nova passa pela
--     ordem. O custo do seminovo continua sendo a soma das peças e os
--     movimentos continuam passando por 'recuperacao'/'desmanche',
--     para o custo sair igual ao de hoje. Nada do histórico antigo é
--     apagado nem alterado.
--  4. A etiqueta "Aguardando conferência" usa o AZUL que já existe.
--     (Não é assunto de banco; fica anotado para a tela.)
--
--  ---------------------------------------------------------------
--  POR QUE NÃO HÁ "CREATE TABLE" DAS ORDENS AQUI
--  ---------------------------------------------------------------
--  Todo o sistema guarda os registros em public.docs (colecao, id,
--  loja, data). A regra de acesso por linha já aceita QUALQUER coleção
--  nova da empresa de quem entrou (colecao_geral: tudo o que não é
--  'config', 'pontos' nem coleção restrita), o adapter já lê e grava,
--  o Realtime já escuta a tabela e a cópia de segurança do sistema já
--  funciona nela. Então as coleções abaixo NÃO precisam de migração —
--  elas passam a existir no primeiro documento gravado, como
--  aconteceu com 'seriepend' (v644) e 'emprestimos' (v610):
--
--    fabordens      a ordem (OF e OM): número, situação, responsável,
--                   prazo, observação, versão, itens[] e eventos[]
--    fabseminovos   o seminovo pronto: ordem, sucata de origem, cor,
--                   produto, série de saída, peças[] e custo
--    fabpendencias  doadora, descarte e devolução esperando o
--                   almoxarife confirmar (com motivo e observação)
--    fabfichas      as fichas de montagem (produto final + partes)
--
--  As CONFIGURAÇÕES da Fabricação são documentos da coleção 'config',
--  que já tem regra de acesso própria (Administrador grava):
--    config/fab_seminovo_cor    cor -> produto seminovo
--    config/fab_lista_pecas     a lista padrão de peças por cor
--    config/fab_motivos         os motivos, por tipo
--    config/fab_valor_sucata    o valor da sucata no custo (padrão 0)
--
--  E a sucata continua na coleção 'usados', ganhando campos NOVOS
--  (nenhum campo sai, nenhum registro é regravado pelo código):
--    numeroInterno   SC-AAAA-00001, só quando a série é vazia ou
--                    repetida ("123456"); serieOriginal guarda o que
--                    estava escrito antes
--    situacaoFab     livre | em_ordem | doadora | descartada |
--                    aguardando_devolucao
--    ordemId         em qual ordem de fabricação ela está
--
--  ---------------------------------------------------------------
--  O QUE ESTE ARQUIVO CRIA, ENTÃO
--  ---------------------------------------------------------------
--   1. a tabela public.fabricacao_operacoes (a trava do clique duplo)
--   2. os dois tipos novos de numeração: 'fabricacao' e 'montagem'
--   3. as funções que respondem QUEM É QUEM na fabricação, iguais às
--      contas do sistema (perfil da ficha, função do perfil, ação
--      "almoxarifado", substituto do estoquista, Gerente,
--      Administrador)
--   4. a trava da operação e a conferência da versão da ordem, que
--      todos os botões das fases seguintes vão usar
--
--  As funções de cada botão (abrir ordem, aceitar, avaliar, finalizar,
--  conferir, montar, desmontar) vêm nas fases 2, 3 e 4, cada uma no
--  seu arquivo, usando as peças criadas aqui.
--
--  Para conferir o que está no ar:
--    select proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace
--     where n.nspname='public' and proname like 'fab\_%' order by 1;
-- =====================================================================


-- ---------------------------------------------------------------------
-- 0. CÓPIA DE SEGURANÇA DO QUE VAI SER TROCADO
--    Só duas funções existentes mudam (as da numeração), e as duas são
--    trocadas por "create or replace", que não guarda a versão anterior.
--    Aqui fica a definição de hoje, em texto, para dar para voltar.
-- ---------------------------------------------------------------------
create schema if not exists backup;

create table if not exists backup.numeracao_fab_20261217 as
select p.proname                      as funcao,
       pg_get_functiondef(p.oid)      as definicao,
       now()                          as copiado_em
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.proname in ('tipo_numerador_valido','base_numerador');
-- esperado: 2 linhas


-- ---------------------------------------------------------------------
-- 1. A TRAVA DO CLIQUE DUPLO  (a única tabela própria da Fabricação)
--
--    Cada botão da Fabricação leva uma CHAVE da operação, montada pela
--    tela a partir do que está sendo feito (ordem + ação + o que mudou)
--    e, por isso, igual se a pessoa apertar duas vezes. O banco grava
--    essa chave numa linha única: a segunda chamada não repete o
--    efeito, ela devolve o resultado da primeira.
--
--    Por que uma TABELA e não um documento em docs: é o `unique` do
--    Postgres que garante "uma vez só". Em docs, dois documentos com
--    ids diferentes contariam como duas operações.
--
--    Ninguém grava aqui pela tela: só as funções da Fabricação, que
--    são security definer. A tela só LÊ (para a janela saber que a
--    operação já tinha sido feita).
-- ---------------------------------------------------------------------
create table if not exists public.fabricacao_operacoes(
  chave      text        primary key,              -- a chave da operação, montada pela tela
  loja       text        not null,                 -- 'mf' ou 'wf' (empresa da ordem)
  acao       text        not null,                 -- 'abrir', 'aceitar', 'finalizar'...
  ordem_id   text,                                 -- a ordem a que ela pertence, quando há
  nome       text        not null default '',      -- quem fez (vem do perfil, nunca da tela)
  resposta   jsonb,                                -- o resultado da PRIMEIRA vez
  criado_em  timestamptz not null default now(),
  concluido_em timestamptz
);
alter table public.fabricacao_operacoes enable row level security;

-- quem é da empresa LÊ as operações da empresa dele; quem tem as duas, as duas.
drop policy if exists fabop_le on public.fabricacao_operacoes;
create policy fabop_le on public.fabricacao_operacoes
  for select to authenticated
  using ( (select public.meu_nome()) is not null
          and public.minha_empresa(loja) );

-- NENHUMA policy de insert, update ou delete, de propósito: com a RLS
-- ligada e sem policy, a gravação direta pela tela é recusada. Quem
-- grava são as funções security definer da Fabricação.
-- ACRÉSCIMO DELE NA APLICAÇÃO (18/12/2026, para o arquivo ficar igual
-- ao banco): além de insert, update e delete, saíram de authenticated
-- também o TRUNCATE (esvaziaria a tabela inteira de uma vez, sem a RLS
-- poder impedir), o REFERENCES (uma tabela de fora apontando para esta
-- prenderia as linhas, impedindo a limpeza das operações velhas) e o
-- TRIGGER (um gatilho preso aqui rodaria junto com as funções da
-- Fabricação). Só o SELECT fica, e mesmo ele passa pela policy acima.
revoke insert, update, delete, truncate, references, trigger
  on public.fabricacao_operacoes from authenticated, anon;
grant select on public.fabricacao_operacoes to authenticated;

create index if not exists ix_fabop_ordem on public.fabricacao_operacoes(loja, ordem_id);

comment on table public.fabricacao_operacoes is
  'Trava do clique duplo da aba Fabricação: a mesma chave nunca roda duas vezes; a segunda chamada recebe o resultado da primeira. 17/12/2026.';


-- ---------------------------------------------------------------------
-- 2. NUMERAÇÃO PRÓPRIA: OF-0001... e OM-0001..., por empresa
--
--    O número sai da MESMA proximo_numero de sempre (tabela
--    public.numeradores, com on conflict), então clique duplo não abre
--    buraco e dois almoxarifes nunca recebem o mesmo número.
--    A função proximo_numero NÃO muda: só as duas listas que ela
--    consulta. O contador é POR EMPRESA (não entra em
--    tipo_numerador_global), como pedido, orçamento e OS.
--
--    As duas funções abaixo são as mesmas de hoje, copiadas linha por
--    linha, com os dois tipos acrescentados — nada mais mudou.
--
--    CORRIGIDO EM 18/12/2026 (conferência do Oráculo, ponto 2): as
--    duas que estão no banco têm "set search_path = public, pg_temp" e
--    as cópias daqui não tinham. Como o create or replace troca a
--    função inteira, aplicar assim APAGARIA essa proteção das duas.
--    Agora elas saem iguais às de hoje — mesmo retorno, mesmo
--    immutable, mesmo search_path e mesmos grants — com só os dois
--    tipos novos a mais.
-- ---------------------------------------------------------------------
create or replace function public.base_numerador(p_tipo text)
returns integer
language sql
immutable
set search_path = public, pg_temp
as $fn$
  select case p_tipo
           when 'pedido'     then 20801
           when 'orcamento'  then 1001
           when 'os'         then 3001
           when 'cliente'    then 1001
           when 'fornecedor' then 1001
           when 'fabricacao' then 1      -- OF-0001 (17/12/2026)
           when 'montagem'   then 1      -- OM-0001 (17/12/2026)
           else 1
         end;
$fn$;

create or replace function public.tipo_numerador_valido(p_tipo text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $fn$
  select p_tipo in ('pedido','orcamento','os','cliente','fornecedor','fabricacao','montagem');
$fn$;

revoke all on function public.base_numerador(text)        from public, anon;
revoke all on function public.tipo_numerador_valido(text) from public, anon;
grant execute on function public.base_numerador(text)        to authenticated, service_role;
grant execute on function public.tipo_numerador_valido(text) to authenticated, service_role;


-- ---------------------------------------------------------------------
-- 3. QUEM É QUEM NA FABRICAÇÃO
--    As mesmas contas do sistema, escritas aqui para o banco conferir
--    de novo — nunca confiar só na tela (regra 2 do comando).
--    Elas LEEM config/usuarios e config/funcoes, que é onde a
--    permissão mora hoje. Nenhuma delas grava nada.
-- ---------------------------------------------------------------------

-- SEGURANÇA ANTES DE CRIAR (18/12): a correção mudou a ASSINATURA de
-- duas funções (fab_funcao_de e fab_tem_acao ganharam a empresa). Um
-- "create or replace" com assinatura diferente não substitui: ele
-- CRIA UMA SEGUNDA função com o mesmo nome, e o banco passaria a ter
-- as duas. Como este arquivo nunca foi aplicado, aqui não deve existir
-- nada — estes drops são só a garantia de que, se alguma versão
-- anterior tiver sido aplicada em algum momento, ela sai antes.
-- Nenhuma delas é usada por qualquer outra coisa do sistema.
drop function if exists public.fab_funcao_de(text);
drop function if exists public.fab_tem_acao(text, text);
drop function if exists public.fab_funcao_por(text);

-- CORRIGIDO EM 18/12/2026 (conferência do Oráculo, ponto 1)
-- -------------------------------------------------------------------
-- O que estava errado: estas funções liam o campo "funcao" da ficha —
-- o CARGO escrito à mão, que é só descritivo e NÃO manda em permissão
-- nenhuma — e, vazio, caíam em perfis.funcao. Quem manda no sistema é
-- o campo "perfil" da ficha:
--     perfilDe(n) = u.perfil || "Vendedor"
--     funcaoDe(n) = funcaoPor(perfilDe(n)) || funcaoPor("Vendedor")
-- Na lista real de hoje isso dava 6 pessoas diferentes do sistema (um
-- Administrador sem cargo escrito e outro com cargo descritivo não
-- seriam Administrador, um Gerente sairia com outro nome, a Financeiro
-- sairia vazia e dois cargos descritivos nem existem em config/funcoes).
-- Agora as contas abaixo são as mesmas do sistema, na mesma ordem.
-- -------------------------------------------------------------------

-- O PERFIL da ficha: é ele que manda. Sem ficha ou sem perfil,
-- "Vendedor". É o perfilDe do sistema.
create or replace function public.fab_perfil_de(p_nome text)
returns text
language sql
stable
set search_path = public, pg_temp
as $fn$
  select coalesce(
           nullif(btrim(coalesce(public.est_usuario(p_nome)->>'perfil','')), ''),
           'Vendedor'
         );
$fn$;

comment on function public.fab_perfil_de(text) is
  'O perfil da ficha em config/usuarios; sem ficha ou sem perfil, Vendedor. Mesmo perfilDe do sistema. 18/12/2026.';

-- A EMPRESA de quem está logado, para achar o documento certo das
-- funções. É o lojaAtual do sistema.
create or replace function public.fab_loja_atual()
returns text
language sql
stable
security definer
set search_path = public, pg_temp
-- CORRIGIDO EM 18/12/2026 (ponto 4): o coalesce foi para FORA da
-- consulta. Sem ficha ativa (service_role, editor SQL, perfil
-- desativado) não vinha linha nenhuma e a função saía NULA; agora o
-- padrão 'mf' vale também nesse caso e ela devolve SEMPRE texto.
as $fn$
  select coalesce(
           (select nullif(btrim(coalesce(p.loja,'')),'')
              from public.perfis p
             where p.user_id = auth.uid() and p.ativo
             limit 1),
           'mf'
         );
$fn$;

comment on function public.fab_loja_atual() is
  'A empresa de CADASTRO de quem está logado (perfis.loja), ou mf. NUNCA devolve nulo. 18/12/2026.';

-- O DOCUMENTO DAS FUNÇÕES, por empresa. Achado em 18/12 conferindo o
-- banco: config/funcoes NÃO é comum às duas empresas — a Minas Filtros
-- usa o id puro 'funcoes' e a WF usa 'wf:funcoes', como manda o
-- idConfigReal do adapter (só a lista de config/usuarios é comum).
-- Lendo só 'funcoes', como estava, a WF receberia a permissão da outra
-- empresa. (config/usuarios continua um só, por isso a est_usuario
-- não leva empresa.)
create or replace function public.fab_id_funcoes(p_loja text)
returns text
language sql
immutable
set search_path = public, pg_temp
as $fn$
  select case when btrim(coalesce(p_loja,'')) = 'wf' then 'wf:funcoes' else 'funcoes' end;
$fn$;

-- A FUNÇÃO de um nome de perfil, como o funcaoPor do sistema: procura
-- em config/funcoes DA EMPRESA pelo nome; não achou e o nome é de
-- almoxarifado antigo ("Estoquista", a mesma regra do ehPerfilAlmox),
-- cai na função de almoxarifado que existir. Devolve o nome ou vazio.
create or replace function public.fab_funcao_por(p_funcao text, p_loja text default null)
returns text
language sql
stable
set search_path = public, pg_temp
as $fn$
  with lista as (
    select btrim(coalesce(x->>'nome','')) as nome,
           row_number() over () as ordem
      from public.docs d,
           lateral jsonb_array_elements(coalesce(d.data->'lista','[]'::jsonb)) x
     where d.colecao = 'config'
       and d.id = public.fab_id_funcoes(coalesce(nullif(btrim(coalesce(p_loja,'')),''),
                                                 public.fab_loja_atual()))
  )
  select coalesce(
           (select nome from lista where nome = btrim(coalesce(p_funcao,'')) order by ordem limit 1),
           case when btrim(coalesce(p_funcao,'')) in ('Almoxarifado','Estoquista')
                then (select nome from lista
                       where nome in ('Almoxarifado','Estoquista')
                       order by ordem limit 1)
                else null end,
           ''
         );
$fn$;

comment on function public.fab_funcao_por(text, text) is
  'A função cadastrada com este nome, na empresa; o nome antigo do almoxarifado cai na função nova. Mesmo funcaoPor do sistema. 18/12/2026.';

-- A FUNÇÃO de alguém, como o funcaoDe do sistema: a função do PERFIL
-- da ficha; não achou nenhuma, a de "Vendedor".
create or replace function public.fab_funcao_de(p_nome text, p_loja text default null)
returns text
language sql
stable
set search_path = public, pg_temp
as $fn$
  select coalesce(
           nullif(public.fab_funcao_por(public.fab_perfil_de(p_nome), p_loja), ''),
           nullif(public.fab_funcao_por('Vendedor', p_loja), ''),
           ''
         );
$fn$;

comment on function public.fab_funcao_de(text, text) is
  'A função que vale para a pessoa, na empresa: a do perfil da ficha, senão a de Vendedor. Mesmo funcaoDe do sistema. 18/12/2026.';

-- TEM A AÇÃO? É o temPerm do sistema, NA MESMA ORDEM:
--   0) a TRAVA DO ADMINISTRADOR vem antes de tudo (ehTravaAdmin):
--      perfil Administrador com uma ação da lista travada é sempre
--      verdadeiro, mesmo que o cadastro tenha tirado dele — é a regra
--      de 27/10, para ninguém se trancar fora do sistema. Faltava aqui
--      (conferência do Oráculo de 18/12, ponto 1).
--   1) o que o cadastro TIRA da pessoa (permMenos) vence o resto;
--   2) o que o cadastro DÁ à pessoa (permMais) vem depois;
--   3) senão vale a lista da FUNÇÃO dela (config/funcoes).
--
-- A lista travada é a mesma do TRAVA_ADMIN do sistema: as telas
-- "permissoes" e "usuarios" e a ação "gerenciarUsuarios". Aqui só as
-- AÇÕES interessam (o banco da Fabricação não pergunta por tela).
--
-- PONTO 4 (18/12): esta função devolve SEMPRE verdadeiro ou falso.
-- Todos os caminhos de saída são "return true", "return false" ou o
-- "return coalesce(tem, false)" do fim — nenhum devolve nulo. Quem
-- chamar mesmo assim embrulha em coalesce(..., false), porque é de
-- graça e protege de uma mudança futura.
create or replace function public.fab_tem_acao(p_nome text, p_acao text, p_loja text default null)
returns boolean
language plpgsql
stable
set search_path = public, pg_temp
as $fn$
declare
  u    jsonb;
  f    text;
  lj   text;
  tem  boolean;
begin
  if coalesce(p_nome,'') = '' or coalesce(p_acao,'') = '' then return false; end if;

  -- 0) trava do Administrador (ehTravaAdmin), antes de permMenos
  if public.fab_perfil_de(p_nome) = 'Administrador'
     and p_acao in ('gerenciarUsuarios') then
    return true;
  end if;

  u := public.est_usuario(p_nome);
  if u is not null then
    if coalesce(u->'permMenos'->'acoes','[]'::jsonb) ? p_acao then return false; end if;
    if coalesce(u->'permMais' ->'acoes','[]'::jsonb) ? p_acao then return true;  end if;
  end if;

  lj := coalesce(nullif(btrim(coalesce(p_loja,'')),''), public.fab_loja_atual());
  f  := public.fab_funcao_de(p_nome, lj);
  if coalesce(f,'') = '' then return false; end if;

  select coalesce(bool_or(coalesce(x->'acoes','[]'::jsonb) ? p_acao), false)
    into tem
    from public.docs d,
         lateral jsonb_array_elements(coalesce(d.data->'lista','[]'::jsonb)) x
   where d.colecao = 'config' and d.id = public.fab_id_funcoes(lj)
     and btrim(coalesce(x->>'nome','')) = f;

  return coalesce(tem, false);
end
$fn$;

comment on function public.fab_tem_acao(text, text, text) is
  'Tem esta ação, na empresa? Mesma conta do temPerm do sistema, na mesma ordem: trava do Administrador, permMenos, permMais, lista da função. 18/12/2026.';

-- O SUBSTITUTO DO ESTOQUISTA (17/11, regra dele): está em
-- config/substituto_almox, por empresa. Na WF o documento é
-- 'wf:substituto_almox', como todas as configurações da segunda
-- empresa; na Minas Filtros é o nome puro.
--
-- CORRIGIDO EM 18/12/2026 (ponto 4 da conferência): o coalesce estava
-- DENTRO do select, e um select com "from ... limit 1" que não acha
-- NENHUMA LINHA não devolve a linha com '': ele não devolve linha
-- nenhuma, e a função sai NULA. Hoje não existe nem
-- config/substituto_almox nem config/wf:substituto_almox, então era
-- sempre esse o caso. Agora o coalesce está FORA, em volta da
-- subconsulta — sem linha, o resultado é '' de verdade.
create or replace function public.fab_substituto_almox(p_loja text)
returns text
language sql
stable
set search_path = public, pg_temp
as $fn$
  select coalesce(
           (select btrim(coalesce(d.data->>'nome',''))
              from public.docs d
             where d.colecao = 'config'
               and d.id = case when btrim(coalesce(p_loja,'')) = 'wf'
                               then 'wf:substituto_almox' else 'substituto_almox' end
             limit 1),
           ''
         );
$fn$;

comment on function public.fab_substituto_almox(text) is
  'O substituto do estoquista daquela empresa, ou vazio. NUNCA devolve nulo. 18/12/2026.';

-- É DO ALMOXARIFADO? = a ação "almoxarifado" (por função ou por
-- usuário) OU o substituto do estoquista daquela empresa. É o ehAlmox.
-- O coalesce de fora é a trava do ponto 4: esta resposta tem de ser
-- verdadeiro ou falso, nunca nula, porque é dela que saem as recusas.
create or replace function public.fab_eh_almox(p_nome text, p_loja text)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $fn$
  select coalesce(
           coalesce(public.fab_tem_acao(p_nome, 'almoxarifado', p_loja), false)
             or (coalesce(btrim(p_nome),'') <> ''
                 and btrim(p_nome) = coalesce(public.fab_substituto_almox(p_loja), '')),
           false
         );
$fn$;

comment on function public.fab_eh_almox(text, text) is
  'A ação almoxarifado naquela empresa, ou o substituto do estoquista dela. NUNCA devolve nulo. 18/12/2026.';

-- Administrador e Gerente são PERFIL da ficha, como no sistema
-- (perfilDe), não o nome da função resolvida: uma empresa que ainda
-- não tenha a função "Gerente" cadastrada não pode fazer o Gerente
-- virar Vendedor aqui dentro. (Corrigido em 18/12, ponto 1.)
create or replace function public.fab_eh_adm(p_nome text)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $fn$
  select coalesce(public.fab_perfil_de(p_nome) = 'Administrador', false);
$fn$;

comment on function public.fab_eh_adm(text) is
  'O perfil da ficha é Administrador? NUNCA devolve nulo. 18/12/2026.';

create or replace function public.fab_eh_gestor(p_nome text)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $fn$
  select coalesce(public.fab_perfil_de(p_nome) in ('Administrador','Gerente'), false);
$fn$;

comment on function public.fab_eh_gestor(text) is
  'O perfil da ficha é Administrador ou Gerente? NUNCA devolve nulo. 18/12/2026.';

-- QUEM CUIDA DA FABRICAÇÃO pelo lado do almoxarifado: receber sucata,
-- abrir, editar e apagar ordem, autorizar requisição, confirmar
-- devolução, descarte e doadora, conferir a entrada e abrir montagem.
create or replace function public.fab_pode_almoxarifado(p_nome text, p_loja text)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $fn$
  select coalesce(public.fab_eh_almox(p_nome, p_loja), false)
      or coalesce(public.fab_eh_gestor(p_nome), false);
$fn$;

comment on function public.fab_pode_almoxarifado(text, text) is
  'Almoxarife (com o substituto), Gerente e Administrador. NUNCA devolve nulo. 18/12/2026.';

-- ---------------------------------------------------------------------
-- A EMPRESA QUE VALE É A DA ORDEM (ponto 5 da conferência de 18/12)
--
-- A fab_loja_atual lê perfis.loja, que é a empresa de CADASTRO da
-- pessoa. Quem entra nas duas empresas e está trabalhando na outra
-- continua com a de cadastro ali. Por isso o p_loja das funções de
-- permissão tem DEFAULT só por comodidade das conferências: nas
-- funções de botão das fases seguintes a empresa é SEMPRE a da ordem
--   v_loja := btrim(coalesce(p_ordem->>'loja',''));
-- e ela é passada por inteiro para fab_tem_acao, fab_eh_almox,
-- fab_funcao_de e fab_pode_almoxarifado. Nenhuma função de botão pode
-- chamar essas quatro sem o p_loja. A fab_eh_almox e a
-- fab_pode_almoxarifado nem têm default, de propósito: quem chama é
-- obrigado a dizer a empresa.
-- (Confirmado em 18/12: as funções que já existem aqui fazem assim —
-- a fab_recusa_ordem confere a empresa pela loja da própria ordem e a
-- fab_abrir_operacao recebe a mesma loja no p_loja.)
-- ---------------------------------------------------------------------


-- ---------------------------------------------------------------------
-- 4. A ORDEM: ACHAR, CONFERIR A EMPRESA E CONFERIR A VERSÃO
--    "Confere antes de agir" (regra 2 do comando): a tela manda a
--    versão que ela tinha; mudou, não grava.
-- ---------------------------------------------------------------------
create or replace function public.fab_ordem(p_id text)
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $fn$
  select d.data
    from public.docs d
   where d.colecao = 'fabordens' and d.id = p_id
   limit 1;
$fn$;

-- devolve '' quando pode seguir, ou o aviso pronto, em português.
create or replace function public.fab_recusa_ordem(
  p_ordem   jsonb,
  p_nome    text,
  p_versao  integer
) returns text
language plpgsql
stable
set search_path = public, pg_temp
as $fn$
declare
  v_loja text;
begin
  if p_ordem is null then
    return 'Esta ordem não existe mais. Atualize a tela.';
  end if;
  if coalesce(p_nome,'') = '' then
    return 'Sem perfil ativo: entre no sistema de novo.';
  end if;

  v_loja := btrim(coalesce(p_ordem->>'loja',''));
  if not public.minha_empresa(v_loja) then
    return 'Esta ordem é de outra empresa.';
  end if;
  if coalesce((p_ordem->>'apagada')::boolean, false) then
    return 'Esta ordem foi apagada. Atualize a tela.';
  end if;
  if p_versao is not null
     and coalesce((p_ordem->>'versao')::integer, 0) <> p_versao then
    return 'Esta ordem foi alterada por outra pessoa. Atualize a tela.';
  end if;

  return '';
end
$fn$;

comment on function public.fab_recusa_ordem(jsonb, text, integer) is
  'Empresa, ordem apagada e versão da ordem, numa conta só. Devolve o aviso em português ou vazio. 17/12/2026.';


-- ---------------------------------------------------------------------
-- 5. A TRAVA DA OPERAÇÃO (sem clique duplo)
--
--    Como se usa, dentro de cada função de botão das fases seguintes:
--
--      -- 1) A PERMISSÃO, SEMPRE ASSIM (regra do ponto 4, 18/12):
--      --    a empresa é a DA ORDEM (v_loja), nunca o padrão, e a
--      --    resposta passa pelo coalesce antes do if. Escrito com
--      --    "is not true", que recusa tanto o falso quanto o nulo.
--      if coalesce(public.fab_pode_almoxarifado(v_nome, v_loja), false) is not true then
--        return jsonb_build_object('erro', 'Só o almoxarifado pode fazer isso.');
--      end if;
--      -- NUNCA escreva "if not public.fab_pode_almoxarifado(...)":
--      -- com nulo o not vira nulo, o if não entra e a recusa some.
--
--      -- 2) a trava do clique duplo
--      ja := public.fab_abrir_operacao(p_chave, v_loja, 'aceitar', p_ordem_id);
--      if ja is not null then
--        return ja;                       -- já tinha sido feito: devolve o de antes
--      end if;
--      ... faz o trabalho, tudo dentro do bloco com exception ...
--      perform public.fab_fechar_operacao(p_chave, v_resposta);
--      return v_resposta;
--
--    O pg_advisory_xact_lock é o que faz o segundo clique ESPERAR o
--    primeiro terminar, em vez de os dois acharem que são o primeiro:
--    sem ele, a linha do outro ainda não estaria visível (ela só
--    aparece depois do commit) e o trabalho sairia em dobro.
--    Dando erro no meio, a transação volta atrás e a linha da operação
--    some junto — o mesmo clique pode ser tentado de novo, de
--    propósito: "nada foi alterado, tente de novo".
-- ---------------------------------------------------------------------
create or replace function public.fab_abrir_operacao(
  p_chave   text,
  p_loja    text,
  p_acao    text,
  p_ordem   text default null
) returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_nome  text := public.meu_nome();
  v_antes jsonb;
begin
  if v_nome is null then
    raise exception 'Sem perfil ativo: a Fabricação exige um colaborador autenticado e ativo.'
      using errcode = '42501';
  end if;
  if coalesce(btrim(p_chave),'') = '' then
    raise exception 'A operação veio sem chave.' using errcode = '22023';
  end if;
  if not public.minha_empresa(btrim(coalesce(p_loja,''))) then
    raise exception 'Esta operação é de outra empresa.' using errcode = '42501';
  end if;

  -- o segundo clique espera o primeiro acabar
  perform pg_advisory_xact_lock(hashtext('fabop:' || btrim(p_chave)));

  select o.resposta into v_antes
    from public.fabricacao_operacoes o
   where o.chave = btrim(p_chave)
   limit 1;

  if found then
    -- já rodou (ou está rodando e terminou agora): devolve o resultado da primeira
    return coalesce(v_antes, '{}'::jsonb) || jsonb_build_object('repetida', true);
  end if;

  insert into public.fabricacao_operacoes (chave, loja, acao, ordem_id, nome)
  values (btrim(p_chave), btrim(coalesce(p_loja,'')), btrim(coalesce(p_acao,'')),
          nullif(btrim(coalesce(p_ordem,'')),''), v_nome);

  return null;   -- é a primeira vez: pode trabalhar
end
$fn$;

-- CORRIGIDO EM 18/12/2026 (conferência do Oráculo, ponto 3): antes
-- esta função só dava o update pela chave, sem conferir nada, e tinha
-- execute para "authenticated". Quem tivesse qualquer login podia
-- chamá-la direto e REESCREVER o resultado de qualquer operação, até
-- de outra empresa. Agora ela confere a chave, a empresa e se a
-- operação já foi concluída — e o grant para authenticated saiu (veja
-- os grants no fim desta seção).
create or replace function public.fab_fechar_operacao(p_chave text, p_resposta jsonb)
returns void
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_chave text := btrim(coalesce(p_chave,''));
  v_loja  text;
  v_feita timestamptz;
begin
  if v_chave = '' then
    raise exception 'A operação veio sem chave.' using errcode = '22023';
  end if;

  select o.loja, o.concluido_em into v_loja, v_feita
    from public.fabricacao_operacoes o
   where o.chave = v_chave
   limit 1;

  if not found then
    raise exception 'Esta operação não foi aberta. Nada foi alterado.'
      using errcode = '22023';
  end if;
  if not public.minha_empresa(coalesce(v_loja,'')) then
    raise exception 'Esta operação é de outra empresa.' using errcode = '42501';
  end if;
  if v_feita is not null then
    -- já concluída: NÃO regrava o resultado da primeira vez
    return;
  end if;

  update public.fabricacao_operacoes
     set resposta = coalesce(p_resposta, '{}'::jsonb),
         concluido_em = now()
   where chave = v_chave
     and concluido_em is null;
end
$fn$;

-- GRANTS — CORRIGIDO EM 18/12/2026 (conferência do Oráculo, ponto 3)
-- As duas funções da TRAVA (abrir e fechar operação) são de uso
-- INTERNO das funções de cada botão. Essas funções de botão também são
-- security definer, então rodam como DONO e chamam estas duas sem
-- precisar de grant nenhum. Dar execute a "authenticated" só servia
-- para qualquer pessoa com login chamá-las por fora — abrindo chaves
-- soltas e reescrevendo resultado de operação. O execute delas saiu.
-- As funções de LEITURA de permissão continuam com execute para
-- authenticated, porque só leem e a tela precisa delas.
revoke all on function public.fab_abrir_operacao(text, text, text, text)  from public, anon, authenticated;
revoke all on function public.fab_fechar_operacao(text, jsonb)            from public, anon, authenticated;
revoke all on function public.fab_perfil_de(text)                         from public, anon;
revoke all on function public.fab_loja_atual()                            from public, anon;
revoke all on function public.fab_id_funcoes(text)                         from public, anon;
revoke all on function public.fab_funcao_por(text, text)                   from public, anon;
revoke all on function public.fab_funcao_de(text, text)                    from public, anon;
revoke all on function public.fab_tem_acao(text, text, text)               from public, anon;
revoke all on function public.fab_substituto_almox(text)                  from public, anon;
revoke all on function public.fab_eh_almox(text, text)                    from public, anon;
revoke all on function public.fab_eh_adm(text)                            from public, anon;
revoke all on function public.fab_eh_gestor(text)                         from public, anon;
revoke all on function public.fab_pode_almoxarifado(text, text)           from public, anon;
revoke all on function public.fab_ordem(text)                             from public, anon;
revoke all on function public.fab_recusa_ordem(jsonb, text, integer)      from public, anon;

-- a trava: SÓ service_role (e o dono). Nada de authenticated.
grant execute on function public.fab_abrir_operacao(text, text, text, text) to service_role;
grant execute on function public.fab_fechar_operacao(text, jsonb)           to service_role;
-- as de leitura: a tela pergunta, então seguem com authenticated
grant execute on function public.fab_perfil_de(text)                        to authenticated, service_role;
grant execute on function public.fab_loja_atual()                           to authenticated, service_role;
grant execute on function public.fab_id_funcoes(text)                        to authenticated, service_role;
grant execute on function public.fab_funcao_por(text, text)                  to authenticated, service_role;
grant execute on function public.fab_funcao_de(text, text)                   to authenticated, service_role;
grant execute on function public.fab_tem_acao(text, text, text)              to authenticated, service_role;
grant execute on function public.fab_substituto_almox(text)                 to authenticated, service_role;
grant execute on function public.fab_eh_almox(text, text)                   to authenticated, service_role;
grant execute on function public.fab_eh_adm(text)                           to authenticated, service_role;
grant execute on function public.fab_eh_gestor(text)                        to authenticated, service_role;
grant execute on function public.fab_pode_almoxarifado(text, text)          to authenticated, service_role;
grant execute on function public.fab_ordem(text)                            to authenticated, service_role;
grant execute on function public.fab_recusa_ordem(jsonb, text, integer)     to authenticated, service_role;


-- =====================================================================
--  CONFERÊNCIAS (só leitura; rodar depois de aplicar)
-- =====================================================================

-- (a) a tabela nasceu, com a RLS ligada e só com a policy de leitura
select c.relname, c.relrowsecurity as rls_ligada,
       (select count(*) from pg_policies p
         where p.schemaname='public' and p.tablename='fabricacao_operacoes') as policies
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
 where n.nspname='public' and c.relname='fabricacao_operacoes';
-- esperado: fabricacao_operacoes | true | 1

-- (b) os dois tipos novos de numeração valem, e os cinco antigos não mudaram
select t as tipo,
       public.tipo_numerador_valido(t) as valido,
       public.base_numerador(t)        as base
  from unnest(array['pedido','orcamento','os','cliente','fornecedor',
                    'fabricacao','montagem','qualquer_coisa']) t;
-- esperado: os cinco antigos com as bases de sempre (20801, 1001, 3001,
--            1001, 1001), fabricacao e montagem válidos com base 1, e
--            qualquer_coisa inválido.

-- (c) NENHUM número foi queimado por este arquivo
select loja, tipo, ultimo from public.numeradores order by loja, tipo;
-- esperado: exatamente as linhas de antes; 'fabricacao' e 'montagem'
--            ainda NÃO aparecem (elas nascem no primeiro número pedido).

-- (d) a trava do clique duplo faz o que promete — a segunda chamada
--     não repete, devolve o de antes. Roda e desfaz.
--
--     ATENÇÃO (18/12): as duas conferem a empresa pela minha_empresa,
--     que olha o perfil de quem está logado. No editor de SQL, que
--     roda sem login de colaborador, elas recusam com "Esta operação é
--     de outra empresa" — isso é o certo, não é defeito. Para ver o
--     bloco abaixo funcionando, rode-o autenticado como um
--     colaborador ativo da empresa 'mf'. Sem isso, pule para o (e3),
--     que prova a mesma trava pelos grants.
begin;
  select public.fab_abrir_operacao('conferencia-17-12','mf','teste') as primeira_vez;
  -- esperado: null (é a primeira vez)
  select public.fab_fechar_operacao('conferencia-17-12', '{"ok":true,"feito":1}'::jsonb);
  select public.fab_abrir_operacao('conferencia-17-12','mf','teste') as segunda_vez;
  -- esperado: {"ok": true, "feito": 1, "repetida": true}
rollback;

-- (e) quem é quem: a conta do banco bate com a do sistema.
--     (sem nome nenhum escrito aqui: a conferência é pela lista real)
select x->>'nome'                                    as colaborador,
       public.fab_perfil_de(x->>'nome')              as perfil,
       public.fab_funcao_de(x->>'nome','mf')         as funcao_mf,
       public.fab_funcao_de(x->>'nome','wf')         as funcao_wf,
       public.fab_eh_almox(x->>'nome','mf')          as almox_mf,
       public.fab_eh_almox(x->>'nome','wf')          as almox_wf,
       public.fab_pode_almoxarifado(x->>'nome','mf') as cuida_da_fabricacao_mf
  from public.docs d,
       lateral jsonb_array_elements(coalesce(d.data->'lista','[]'::jsonb)) x
 where d.colecao='config' and d.id='usuarios'
   and coalesce(x->>'ativo','true') <> 'false'
 order by 1;
-- esperado: verdadeiro só para quem tem a ação "almoxarifado" hoje
--            (por função ou por usuário), para o substituto de cada
--            empresa, para o Gerente e para o Administrador.


-- (e2) A PROVA DO PONTO 1 (18/12): para TODOS os usuários ativos, a
--      conta do banco tem de bater com a do sistema, em duas coisas:
--        · o perfil lido pelo banco = o perfil da ficha;
--        · a ação "almoxarifado" pelo banco = a mesma conta refeita
--          aqui do zero, sem usar nenhuma função fab_* (permMenos,
--          permMais e, senão, a lista da função do perfil, com o nome
--          antigo do almoxarifado caindo na função nova).
--      Esta consulta devolve SÓ as diferenças.
--      >>> esperado: NENHUMA LINHA. <<<
--      A conta é feita NAS DUAS EMPRESAS, porque config/funcoes é de
--      cada uma ('funcoes' na Minas Filtros, 'wf:funcoes' na WF).
with empresas as (
  select unnest(array['mf','wf']) as loja
), ativos as (
  select x as ficha,
         btrim(coalesce(x->>'nome','')) as nome,
         coalesce(nullif(btrim(coalesce(x->>'perfil','')),''),'Vendedor') as perfil
    from public.docs d,
         lateral jsonb_array_elements(coalesce(d.data->'lista','[]'::jsonb)) x
   where d.colecao='config' and d.id='usuarios'
     and coalesce(x->>'ativo','true') <> 'false'
), funcoes as (
  select case when d.id like 'wf:%' then 'wf' else 'mf' end as loja,
         btrim(coalesce(x->>'nome','')) as nome,
         coalesce(x->'acoes','[]'::jsonb) as acoes,
         row_number() over (partition by d.id) as ordem
    from public.docs d,
         lateral jsonb_array_elements(coalesce(d.data->'lista','[]'::jsonb)) x
   where d.colecao='config' and d.id in ('funcoes','wf:funcoes')
), pelo_sistema as (
  select e.loja, a.nome, a.perfil,
         case
           when coalesce(a.ficha->'permMenos'->'acoes','[]'::jsonb) ? 'almoxarifado' then false
           when coalesce(a.ficha->'permMais' ->'acoes','[]'::jsonb) ? 'almoxarifado' then true
           else coalesce((
             select f.acoes ? 'almoxarifado' from funcoes f
              where f.loja = e.loja
                and f.nome = coalesce(
                      (select f2.nome from funcoes f2
                        where f2.loja = e.loja and f2.nome = a.perfil order by f2.ordem limit 1),
                      case when a.perfil in ('Almoxarifado','Estoquista')
                           then (select f3.nome from funcoes f3
                                  where f3.loja = e.loja
                                    and f3.nome in ('Almoxarifado','Estoquista')
                                  order by f3.ordem limit 1) end,
                      (select f4.nome from funcoes f4
                        where f4.loja = e.loja and f4.nome = 'Vendedor' order by f4.ordem limit 1))
              order by f.ordem limit 1), false)
         end as almox_sistema
    from empresas e cross join ativos a
)
select s.loja                             as empresa,
       s.nome                             as colaborador,
       s.perfil                           as perfil_da_ficha,
       public.fab_perfil_de(s.nome)       as perfil_pelo_banco,
       s.almox_sistema                    as almoxarifado_pelo_sistema,
       public.fab_tem_acao(s.nome,'almoxarifado',s.loja) as almoxarifado_pelo_banco
  from pelo_sistema s
 where public.fab_perfil_de(s.nome) is distinct from s.perfil
    or public.fab_tem_acao(s.nome,'almoxarifado',s.loja) is distinct from s.almox_sistema
 order by 1, 2;
-- esperado: nenhuma linha. Vindo linha, o banco pensa diferente da
--            tela e a aplicação NÃO deve seguir.


-- (e3) A PROVA DO PONTO 3 (18/12): a trava do clique duplo não pode
--      ser chamada por quem tem só um login.
select p.proname,
       has_function_privilege('authenticated', p.oid, 'execute') as authenticated_executa,
       has_function_privilege('service_role',  p.oid, 'execute') as service_role_executa
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.proname in ('fab_abrir_operacao','fab_fechar_operacao')
 order by 1;
-- esperado: as duas com authenticated_executa = false e
--            service_role_executa = true.

-- (e4) A PROVA DO PONTO 4 (18/12): NENHUMA RESPOSTA DE PERMISSÃO SAI
--      NULA, nem com o substituto do estoquista sem cadastrar — que é
--      exatamente a situação de hoje (não existe
--      config/substituto_almox nem config/wf:substituto_almox).
--      Roda para TODOS os usuários ativos das duas empresas.
with gente as (
  select btrim(coalesce(x->>'nome','')) as nome,
         btrim(coalesce(x->>'perfil','')) as perfil
    from public.docs d,
         lateral jsonb_array_elements(coalesce(d.data->'lista','[]'::jsonb)) x
   where d.colecao = 'config' and d.id = 'usuarios'
     and coalesce((x->>'ativo')::boolean, true)
     and btrim(coalesce(x->>'nome','')) <> ''
), emp as (
  select * from (values ('mf'), ('wf')) as e(loja)
), conta as (
  select g.nome, g.perfil, e.loja,
         public.fab_substituto_almox(e.loja)            as substituto,
         public.fab_tem_acao(g.nome,'almoxarifado',e.loja) as tem_acao,
         public.fab_eh_almox(g.nome, e.loja)            as eh_almox,
         public.fab_eh_gestor(g.nome)                   as eh_gestor,
         public.fab_pode_almoxarifado(g.nome, e.loja)   as pode
    from gente g cross join emp e
)
select nome, perfil, loja, substituto, tem_acao, eh_almox, eh_gestor, pode
  from conta
 where substituto is null            -- tem de ser '' e não nulo
    or tem_acao  is null
    or eh_almox  is null
    or eh_gestor is null
    or pode      is null
    -- e o resultado tem de ser o combinado: almoxarifado, Gerente
    -- ou Administrador, e mais ninguém
    or pode <> (tem_acao or eh_gestor
                or (substituto <> '' and nome = substituto))
 order by nome, loja;
-- esperado: NENHUMA LINHA. Antes da correção, todas as pessoas que
-- não são do almoxarifado apareciam aqui com eh_almox e pode nulos.

-- (e4b) e um nome que não existe na lista devolve falso, nunca nulo:
select public.fab_substituto_almox('mf')                      as substituto_mf,
       public.fab_substituto_almox('wf')                      as substituto_wf,
       public.fab_tem_acao('','almoxarifado','mf')            as sem_nome_acao,
       public.fab_eh_almox('','mf')                           as sem_nome_almox,
       public.fab_eh_almox('nome que nao existe','mf')        as inexistente_almox,
       public.fab_eh_gestor('nome que nao existe')            as inexistente_gestor,
       public.fab_pode_almoxarifado('nome que nao existe','mf') as inexistente_pode,
       public.fab_pode_almoxarifado('nome que nao existe','wf') as inexistente_pode_wf;
-- esperado: os dois substitutos = '' (string vazia, NÃO nulo) e os
-- seis seguintes = false. Nenhum nulo em lugar nenhum.

-- (f) a conferência da versão da ordem (nenhuma ordem existe ainda:
--     a conta é feita em cima de um documento montado na hora)
select public.fab_recusa_ordem(
         jsonb_build_object('loja','mf','versao',3), public.meu_nome(), 3) as versao_igual,
       public.fab_recusa_ordem(
         jsonb_build_object('loja','mf','versao',4), public.meu_nome(), 3) as versao_mudou,
       public.fab_recusa_ordem(null, public.meu_nome(), 1)                 as ordem_sumiu;
-- esperado: '' | 'Esta ordem foi alterada por outra pessoa. Atualize a tela.'
--            | 'Esta ordem não existe mais. Atualize a tela.'


-- =====================================================================
--  COMO VOLTAR ATRÁS (nada depende disto, então a volta é limpa)
-- =====================================================================
-- 1) as funções novas:
--    drop function if exists public.fab_fechar_operacao(text, jsonb);
--    drop function if exists public.fab_abrir_operacao(text, text, text, text);
--    drop function if exists public.fab_recusa_ordem(jsonb, text, integer);
--    drop function if exists public.fab_ordem(text);
--    drop function if exists public.fab_pode_almoxarifado(text, text);
--    drop function if exists public.fab_eh_gestor(text);
--    drop function if exists public.fab_eh_adm(text);
--    drop function if exists public.fab_eh_almox(text, text);
--    drop function if exists public.fab_substituto_almox(text);
--    drop function if exists public.fab_tem_acao(text, text, text);
--    drop function if exists public.fab_funcao_de(text, text);
--    drop function if exists public.fab_funcao_por(text, text);
--    drop function if exists public.fab_id_funcoes(text);
--    drop function if exists public.fab_loja_atual();
--    drop function if exists public.fab_perfil_de(text);
--
-- 2) a tabela da trava (ela só guarda chaves de operação; nenhum
--    registro do sistema mora nela):
--    drop table if exists public.fabricacao_operacoes;
--
-- 3) a numeração, de volta ao que era, pela cópia do item 0:
--    select definicao from backup.numeracao_fab_20261217 order by funcao;
--    -- e rodar as duas definições que aparecerem.
--
-- Os números já emitidos para 'fabricacao' e 'montagem' continuam na
-- tabela numeradores (nada se apaga): voltando atrás, a proximo_numero
-- passa a recusar esses dois tipos de novo, e as linhas ficam lá,
-- paradas, sem atrapalhar nenhuma outra numeração.
-- =====================================================================
