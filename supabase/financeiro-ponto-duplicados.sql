-- =====================================================================================
-- ABA FINANCEIRO · PONTO DUPLICADO (01/12/2026) — PROPOSTA, NÃO APLICADA
-- Espera a conferência do Oráculo e o sim do Wagner. Uma alteração de banco por vez.
--
-- O que acontecia: a batida não tinha trava; cada toque a mais enquanto a batida esperava
-- (hora do servidor, câmera, localização) criava OUTRO documento do mesmo dia. O sistema
-- (v635) junta os documentos do dia na conta e trava a batida repetida.
-- Aqui fica a arrumação no banco, EM ORDEM, cada parte aplicada separada:
--
--   PASSO 0 — a lista (só leitura).
--   PARTE A — a nova pedir_ajuste_ponto: ignora `duplicadoDe` e grava no PRINCIPAL do dia.
--             ANTES da Parte 1 (senão o pedido pode cair num documento marcado, que a conta
--             ignora, e o ajuste aprovado se perde).
--   PARTE 1 — marcar cada documento sobrando com `duplicadoDe` = id do principal.
--             NADA é apagado; a batida, a foto e o ajuste ficam como estão.
--   PARTE 2 — o índice único (pessoa, empresa, data) que ignora os marcados.
--             Por último: depois da Parte 1 E da v635 (trava da batida) publicada.
--
-- PRINCIPAL do dia (a MESMA escolha do sistema, `principalDoDia` no sistema-minas.html):
-- o documento com mais batidas; empatando, o mais antigo (a batida com o `em` mais cedo;
-- sem nenhuma, `criadoEm`); empatando de novo, o menor id. Documento marcado `duplicadoDe`
-- nunca é principal.
--
-- Nenhum nome de pessoa fica neste arquivo: a lista sai da consulta, na hora.
-- =====================================================================================


-- =====================================================================================
-- PASSO 0 — A LISTA (só leitura). Rode antes e confira com o Oráculo.
-- Cada linha: empresa, pessoa, data, quantos documentos no dia, a ordem (1 = principal),
-- o id, o que acontece com ele e as batidas (entrada, saída do almoço, volta, saída).
-- Em 01/12/2026: 9 dias com repetição, 22 documentos, 13 a marcar (dias com 2, 3 e 4), só MF.
-- =====================================================================================
with p as (
  select d.id, d.loja, d.data->>'colaborador' as pessoa, d.data->>'data' as dia,
    (select count(*) from unnest(array['checkin','almocoIni','almocoFim','checkout']) k
      where coalesce(d.data->k->>'hora','') <> '') as nbat,
    coalesce((select min(d.data->k->>'em') from unnest(array['checkin','almocoIni','almocoFim','checkout']) k
      where coalesce(d.data->k->>'em','') <> ''), d.data->>'criadoEm', '9999') as nasc,
    concat_ws(' ', coalesce(d.data->'checkin'->>'hora','-'), coalesce(d.data->'almocoIni'->>'hora','-'),
      coalesce(d.data->'almocoFim'->>'hora','-'), coalesce(d.data->'checkout'->>'hora','-')) as batidas
  from public.docs d
  where d.colecao = 'pontos' and not (d.data ? 'duplicadoDe')
), g as (
  select *, count(*) over (partition by loja, pessoa, dia) as n,
    row_number() over (partition by loja, pessoa, dia order by nbat desc, nasc, id) as ordem,
    first_value(id) over (partition by loja, pessoa, dia order by nbat desc, nasc, id) as principal
  from p
)
select loja as empresa, pessoa, dia, n as documentos_no_dia, ordem,
       id, case when ordem = 1 then 'fica (principal)' else 'marcar duplicadoDe = ' || principal end as o_que_acontece,
       batidas
  from g where n > 1
 order by dia, pessoa, ordem;


-- =====================================================================================
-- PARTE A — A NOVA pedir_ajuste_ponto (aplicar ANTES da Parte 1)
-- Muda SÓ a escolha do documento do dia e a lista dos pedidos já pendentes:
--   * documento com `duplicadoDe` não conta;
--   * grava no PRINCIPAL (mais batidas; empate, o mais antigo; depois o menor id);
--   * "já há um pedido esperando" olha os pendentes de TODOS os documentos do dia (sem os
--     marcados), como a tela, que mostra o dia juntado;
--   * o horário "de antes" vem do principal; se ele não tem aquela batida, a do dia juntado
--     (entrada a mais cedo, saída a mais tarde, almoço a mais cedo).
-- Todo o resto (quem pode, empresa, futuro, formato do pedido, criar sem batida) é igual.
-- =====================================================================================
begin;

create schema if not exists backup;

-- A.1 CÓPIA da definição ATUAL, exatamente como está no banco
create table backup.fn_pedir_ajuste_ponto_20261201 as
select now() as copiado_em, p.oid::regprocedure::text as assinatura, pg_get_functiondef(p.oid) as definicao
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname = 'pedir_ajuste_ponto';

-- A.2 a nova definição (mesma assinatura: as permissões de execução continuam as mesmas)
create or replace function public.pedir_ajuste_ponto(p_loja text, p_data date, p_id text, p_solicitacoes jsonb)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_nome  text := public.meu_nome();
  v_hoje  date := (now() at time zone 'America/Sao_Paulo')::date;
  v_doc_id text; v_doc jsonb;
  v_marcs text[] := '{}';
  v_novas jsonb := '[]'::jsonb;
  v_res   jsonb;
  s jsonb; v_id text; v_de text;
  nomes jsonb := '{"checkin":"a entrada","almocoIni":"a saída do almoço","almocoFim":"a volta do almoço","checkout":"a saída"}';
begin
  if v_nome is null then raise exception 'Seu cadastro não foi encontrado. Saia do sistema e entre de novo.'; end if;
  if p_loja is null or not (p_loja = any(public.minhas_lojas()) or public.vejo_todas_lojas()) then
    raise exception 'Esta empresa não é a do seu cadastro.'; end if;
  if p_data is null then raise exception 'Escolha o dia.'; end if;
  if p_data > v_hoje then raise exception 'O dia não pode ser no futuro.'; end if;
  if p_solicitacoes is null or jsonb_typeof(p_solicitacoes) <> 'array'
     or jsonb_array_length(p_solicitacoes) = 0 or jsonb_array_length(p_solicitacoes) > 4 then
    raise exception 'Informe o horário certo de pelo menos uma marcação.'; end if;

  -- 01/12: o PRINCIPAL do dia, sem os marcados duplicadoDe (a mesma escolha do sistema)
  select d.id, d.data into v_doc_id, v_doc
    from docs d
   where d.colecao = 'pontos' and d.loja = p_loja
     and d.data->>'colaborador' = v_nome and d.data->>'data' = p_data::text
     and not (d.data ? 'duplicadoDe')
   order by
     (select count(*) from unnest(array['checkin','almocoIni','almocoFim','checkout']) k
       where coalesce(d.data->k->>'hora','') <> '') desc,
     coalesce((select min(d.data->k->>'em') from unnest(array['checkin','almocoIni','almocoFim','checkout']) k
       where coalesce(d.data->k->>'em','') <> ''), d.data->>'criadoEm', '9999'),
     d.id
   limit 1
   for update;

  -- 01/12: os pendentes de TODOS os documentos do dia (sem os marcados)
  select coalesce(array_agg(x->>'marc'), '{}') into v_marcs
    from docs d, jsonb_array_elements(coalesce(d.data->'solicitacoes','[]'::jsonb)) x
   where d.colecao = 'pontos' and d.loja = p_loja
     and d.data->>'colaborador' = v_nome and d.data->>'data' = p_data::text
     and not (d.data ? 'duplicadoDe')
     and x->>'status' = 'pendente';

  for s in select e from jsonb_array_elements(p_solicitacoes) e loop
    if coalesce(s->>'marc','') not in ('checkin','almocoIni','almocoFim','checkout') then
      raise exception 'Marcação inválida no pedido.'; end if;
    if coalesce(s->>'hora','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
      raise exception 'Horário inválido no pedido.'; end if;
    if length(trim(coalesce(s->>'motivo',''))) = 0 then
      raise exception 'Escreva o motivo do pedido.'; end if;
    if (s->>'marc') = any(v_marcs) then
      raise exception 'Já há um pedido esperando resposta para %.', nomes->>(s->>'marc'); end if;
    v_marcs := v_marcs || (s->>'marc');
    -- o horário de antes vem do banco, não da tela: do principal; sem ele, do dia juntado
    v_de := nullif(v_doc->(s->>'marc')->>'hora','');
    if v_de is null then
      select case when (s->>'marc') = 'checkout' then max(d.data->(s->>'marc')->>'hora')
                  else min(d.data->(s->>'marc')->>'hora') end
        into v_de
        from docs d
       where d.colecao = 'pontos' and d.loja = p_loja
         and d.data->>'colaborador' = v_nome and d.data->>'data' = p_data::text
         and not (d.data ? 'duplicadoDe')
         and coalesce(d.data->(s->>'marc')->>'hora','') <> '';
    end if;
    v_novas := v_novas || jsonb_build_array(jsonb_build_object(
      'id',     coalesce(nullif(s->>'id',''), gen_random_uuid()::text),
      'grupo',  coalesce(s->>'grupo',''),
      'marc',   s->>'marc',
      'hora',   s->>'hora',
      'de',     coalesce(v_de,''),
      'motivo', left(trim(s->>'motivo'), 500),
      'por',    v_nome,
      'em',     to_char(now() at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
      'quando', to_char(now() at time zone 'America/Sao_Paulo','YYYY-MM-DD HH24:MI'),
      'status', 'pendente'));
  end loop;

  if v_doc_id is not null then
    update docs
       set data = jsonb_set(data, '{solicitacoes}', coalesce(data->'solicitacoes','[]'::jsonb) || v_novas),
           atualizado_em = now()
     where colecao = 'pontos' and id = v_doc_id
     returning data into v_res;
  else
    v_id := coalesce(nullif(p_id,''), gen_random_uuid()::text);
    if exists (select 1 from docs where colecao = 'pontos' and id = v_id) then v_id := gen_random_uuid()::text; end if;
    v_res := jsonb_build_object('id', v_id, 'loja', p_loja, 'colaborador', v_nome, 'data', p_data::text,
                                'solicitacoes', v_novas);
    insert into docs(colecao, id, loja, data) values ('pontos', v_id, p_loja, v_res);
  end if;
  return v_res;
end $$;

-- A.3 CONFERÊNCIA antes do commit: a cópia tem 1 linha e a função nova está no lugar
select (select count(*) from backup.fn_pedir_ajuste_ponto_20261201) as copias,
       (select pg_get_functiondef('public.pedir_ajuste_ponto(text,date,text,jsonb)'::regprocedure) like '%duplicadoDe%') as nova_no_lugar;

commit;   -- ou rollback; se a conferência não bater

-- COMO VOLTAR ATRÁS DA PARTE A (põe de volta a definição copiada, exatamente como era):
--   do $$ begin
--     execute (select definicao from backup.fn_pedir_ajuste_ponto_20261201 limit 1);
--   end $$;
-- (A mesma definição antiga também está em supabase/pedido-ajuste-ponto.sql.)


-- =====================================================================================
-- PARTE 1 — MARCAR OS SOBRANDO (depois da Parte A; uma transação só)
-- =====================================================================================
begin;

create schema if not exists backup;

-- 1.1 CÓPIA DE SEGURANÇA de TODOS os documentos dos dias repetidos (principal e sobrando),
--     exatamente como estão agora.
create table backup.pontos_duplicados_20261201 as
select d.*
  from public.docs d
 where d.colecao = 'pontos'
   and (d.loja, d.data->>'colaborador', d.data->>'data') in (
        select loja, data->>'colaborador', data->>'data'
          from public.docs
         where colecao = 'pontos' and not (data ? 'duplicadoDe')
         group by 1, 2, 3
        having count(*) > 1);

-- 1.2 A marcação: só acrescenta `duplicadoDe` (id do principal) e `duplicadoMarcadoEm`
--     (o registro de quando e por quê) nos que NÃO são o principal. Nada mais muda.
with p as (
  select d.id, d.loja, d.data->>'colaborador' as pessoa, d.data->>'data' as dia,
    (select count(*) from unnest(array['checkin','almocoIni','almocoFim','checkout']) k
      where coalesce(d.data->k->>'hora','') <> '') as nbat,
    coalesce((select min(d.data->k->>'em') from unnest(array['checkin','almocoIni','almocoFim','checkout']) k
      where coalesce(d.data->k->>'em','') <> ''), d.data->>'criadoEm', '9999') as nasc
  from public.docs d
  where d.colecao = 'pontos' and not (d.data ? 'duplicadoDe')
), g as (
  select id, count(*) over (partition by loja, pessoa, dia) as n,
    row_number() over (partition by loja, pessoa, dia order by nbat desc, nasc, id) as ordem,
    first_value(id) over (partition by loja, pessoa, dia order by nbat desc, nasc, id) as principal
  from p
)
update public.docs d
   set data = d.data || jsonb_build_object(
         'duplicadoDe', g.principal,
         'duplicadoMarcadoEm', jsonb_build_object(
            'quando', to_char(now() at time zone 'America/Sao_Paulo', 'YYYY-MM-DD HH24:MI'),
            'motivo', 'documento repetido do mesmo dia (batida sem trava); o dia vale pelo principal',
            'copia', 'backup.pontos_duplicados_20261201')),
       atualizado_em = now()
  from g
 where d.colecao = 'pontos' and d.id = g.id and g.n > 1 and g.ordem > 1;

-- 1.3 CONFERÊNCIA antes do commit (em 01/12 tem de dar: marcados = 13; restam_repetidos = 0;
--     na_copia = 22 — se um dia repetido novo tiver nascido, os números sobem juntos).
--     Se não bater, ROLLBACK.
select
  (select count(*) from public.docs where colecao = 'pontos' and data ? 'duplicadoDe') as marcados,
  (select count(*) from (select 1 from public.docs
     where colecao = 'pontos' and not (data ? 'duplicadoDe')
     group by loja, data->>'colaborador', data->>'data' having count(*) > 1) x) as restam_repetidos,
  (select count(*) from backup.pontos_duplicados_20261201) as na_copia;

commit;   -- ou rollback; se a conferência não bater

-- COMO VOLTAR ATRÁS DA PARTE 1 (tira só as duas marcas; o resto do documento não foi tocado):
--   update public.docs d
--      set data = d.data - 'duplicadoDe' - 'duplicadoMarcadoEm', atualizado_em = now()
--    where d.colecao = 'pontos'
--      and d.id in (select id from backup.pontos_duplicados_20261201)
--      and d.data ? 'duplicadoDe';
-- (Se algo mais tiver mudado, a cópia guarda o documento inteiro como era em
--  backup.pontos_duplicados_20261201, coluna data.)


-- =====================================================================================
-- PARTE 2 — O ÍNDICE ÚNICO (por último: depois da Parte 1 E da v635 publicada)
-- Um documento por pessoa, empresa e data, sem contar os marcados `duplicadoDe`.
-- `concurrently` não trava a tabela e NÃO pode rodar dentro de begin/commit.
-- Se acusar repetição, é porque nasceu um novo depois da Parte 1: rode o Passo 0 e a Parte 1
-- de novo (a cópia de segurança já existe: troque o nome da tabela da 1.1 por outro dia).
-- Depois dele, se dois aparelhos baterem a ENTRADA do mesmo dia no mesmo instante, o segundo é
-- recusado pelo banco: o sistema mostra "A batida NÃO foi gravada" e a pessoa bate de novo.
-- =====================================================================================
create unique index concurrently if not exists docs_pontos_um_por_dia
    on public.docs (loja, (data->>'colaborador'), (data->>'data'))
 where colecao = 'pontos' and not (data ? 'duplicadoDe');

-- COMO VOLTAR ATRÁS DA PARTE 2:
--   drop index concurrently if exists public.docs_pontos_um_por_dia;
