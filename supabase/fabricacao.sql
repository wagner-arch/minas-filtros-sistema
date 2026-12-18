-- =====================================================================
--  ABA FABRICAÇÃO — ESTRUTURA (FASE 1)
--  Fabricação de seminovo (OF) e Montagem (OM)
--  Escrito em 17/12/2026 para o Oráculo conferir e aplicar.
--
--  >>> NADA AQUI FOI APLICADO NO BANCO. <<<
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
--      contas do sistema (ação "almoxarifado", substituto do
--      estoquista, Gerente, Administrador)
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
revoke insert, update, delete on public.fabricacao_operacoes from authenticated, anon;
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
-- ---------------------------------------------------------------------
create or replace function public.base_numerador(p_tipo text)
returns integer
language sql
immutable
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

-- a função (perfil) de alguém, como o funcaoDe do sistema: o que está
-- na ficha; sem ficha, o que está no perfil do login.
create or replace function public.fab_funcao_de(p_nome text)
returns text
language sql
stable
set search_path = public, pg_temp
as $fn$
  select coalesce(
           nullif(btrim(coalesce(public.est_usuario(p_nome)->>'funcao','')), ''),
           nullif(btrim(coalesce(
             (select pf.funcao from public.perfis pf
               where pf.nome = p_nome and pf.ativo limit 1), '')), ''),
           ''
         );
$fn$;

-- TEM A AÇÃO? É o temPerm do sistema, na mesma ordem:
--   1) o que o cadastro TIRA da pessoa (permMenos) vence tudo;
--   2) o que o cadastro DÁ à pessoa (permMais) vem depois;
--   3) senão vale a lista da FUNÇÃO dela (config/funcoes).
create or replace function public.fab_tem_acao(p_nome text, p_acao text)
returns boolean
language plpgsql
stable
set search_path = public, pg_temp
as $fn$
declare
  u jsonb;
  f text;
  tem boolean;
begin
  if coalesce(p_nome,'') = '' or coalesce(p_acao,'') = '' then return false; end if;

  u := public.est_usuario(p_nome);
  if u is not null then
    if coalesce(u->'permMenos'->'acoes','[]'::jsonb) ? p_acao then return false; end if;
    if coalesce(u->'permMais' ->'acoes','[]'::jsonb) ? p_acao then return true;  end if;
  end if;

  f := public.fab_funcao_de(p_nome);
  if coalesce(f,'') = '' then return false; end if;

  select coalesce(bool_or(coalesce(x->'acoes','[]'::jsonb) ? p_acao), false)
    into tem
    from public.docs d,
         lateral jsonb_array_elements(coalesce(d.data->'lista','[]'::jsonb)) x
   where d.colecao = 'config' and d.id = 'funcoes'
     and x->>'nome' = f;

  return coalesce(tem, false);
end
$fn$;

comment on function public.fab_tem_acao(text, text) is
  'Tem esta ação? Mesma conta do temPerm do sistema (permMenos, permMais, lista da função). 17/12/2026.';

-- O SUBSTITUTO DO ESTOQUISTA (17/11, regra dele): está em
-- config/substituto_almox, por empresa. Na WF o documento é
-- 'wf:substituto_almox', como todas as configurações da segunda
-- empresa; na Minas Filtros é o nome puro.
create or replace function public.fab_substituto_almox(p_loja text)
returns text
language sql
stable
set search_path = public, pg_temp
as $fn$
  select coalesce(btrim(coalesce(d.data->>'nome','')), '')
    from public.docs d
   where d.colecao = 'config'
     and d.id = case when btrim(coalesce(p_loja,'')) = 'wf'
                     then 'wf:substituto_almox' else 'substituto_almox' end
   limit 1;
$fn$;

-- É DO ALMOXARIFADO? = a ação "almoxarifado" (por função ou por
-- usuário) OU o substituto do estoquista daquela empresa. É o ehAlmox.
create or replace function public.fab_eh_almox(p_nome text, p_loja text)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $fn$
  select public.fab_tem_acao(p_nome, 'almoxarifado')
      or (coalesce(btrim(p_nome),'') <> '' and btrim(p_nome) = public.fab_substituto_almox(p_loja));
$fn$;

create or replace function public.fab_eh_adm(p_nome text)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $fn$
  select public.fab_funcao_de(p_nome) = 'Administrador';
$fn$;

create or replace function public.fab_eh_gestor(p_nome text)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $fn$
  select public.fab_funcao_de(p_nome) in ('Administrador','Gerente');
$fn$;

-- QUEM CUIDA DA FABRICAÇÃO pelo lado do almoxarifado: receber sucata,
-- abrir, editar e apagar ordem, autorizar requisição, confirmar
-- devolução, descarte e doadora, conferir a entrada e abrir montagem.
create or replace function public.fab_pode_almoxarifado(p_nome text, p_loja text)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $fn$
  select public.fab_eh_almox(p_nome, p_loja) or public.fab_eh_gestor(p_nome);
$fn$;

comment on function public.fab_pode_almoxarifado(text, text) is
  'Almoxarife (com o substituto), Gerente e Administrador. 17/12/2026.';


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

create or replace function public.fab_fechar_operacao(p_chave text, p_resposta jsonb)
returns void
language sql
volatile
security definer
set search_path = public, pg_temp
as $fn$
  update public.fabricacao_operacoes
     set resposta = coalesce(p_resposta, '{}'::jsonb),
         concluido_em = now()
   where chave = btrim(coalesce(p_chave,''));
$fn$;

revoke all on function public.fab_abrir_operacao(text, text, text, text)  from public, anon;
revoke all on function public.fab_fechar_operacao(text, jsonb)            from public, anon;
revoke all on function public.fab_funcao_de(text)                         from public, anon;
revoke all on function public.fab_tem_acao(text, text)                    from public, anon;
revoke all on function public.fab_substituto_almox(text)                  from public, anon;
revoke all on function public.fab_eh_almox(text, text)                    from public, anon;
revoke all on function public.fab_eh_adm(text)                            from public, anon;
revoke all on function public.fab_eh_gestor(text)                         from public, anon;
revoke all on function public.fab_pode_almoxarifado(text, text)           from public, anon;
revoke all on function public.fab_ordem(text)                             from public, anon;
revoke all on function public.fab_recusa_ordem(jsonb, text, integer)      from public, anon;

grant execute on function public.fab_abrir_operacao(text, text, text, text) to authenticated, service_role;
grant execute on function public.fab_fechar_operacao(text, jsonb)           to authenticated, service_role;
grant execute on function public.fab_funcao_de(text)                        to authenticated, service_role;
grant execute on function public.fab_tem_acao(text, text)                   to authenticated, service_role;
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
       public.fab_funcao_de(x->>'nome')              as funcao,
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
--    drop function if exists public.fab_tem_acao(text, text);
--    drop function if exists public.fab_funcao_de(text);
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
