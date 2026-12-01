-- =====================================================================================
-- ABA FINANCEIRO · PONTO DUPLICADO (01/12/2026) — PROPOSTA, NÃO APLICADA
-- Espera a conferência do Oráculo e o sim do Wagner. Uma alteração de banco por vez.
--
-- O que acontecia: a batida não tinha trava; cada toque a mais enquanto a batida esperava
-- (hora do servidor, câmera, localização) criava OUTRO documento do mesmo dia. O sistema
-- (a partir desta versão) junta os documentos do dia na conta e trava a batida repetida.
-- Aqui fica só a arrumação no banco, em DUAS PARTES SEPARADAS:
--
--   PARTE 1 — marcar cada documento sobrando com `duplicadoDe` = id do principal.
--             NADA é apagado; a batida, a foto e o ajuste ficam como estão.
--   PARTE 2 — o índice único (pessoa, empresa, data) que ignora os marcados.
--             SÓ depois da Parte 1 E depois que a trava da batida estiver publicada.
--
-- PRINCIPAL do dia (a MESMA regra do sistema, `principalDoDia`): o documento com mais
-- batidas; empatando, o mais antigo (a batida com o `em` mais cedo; sem ela, `criadoEm`);
-- empatando de novo, o menor id. Documento já marcado `duplicadoDe` nunca é principal.
--
-- Nenhum nome de pessoa fica neste arquivo: a lista sai da consulta, na hora.
-- =====================================================================================


-- =====================================================================================
-- PASSO 0 — A LISTA (só leitura). Rode antes e confira com o Oráculo.
-- Cada linha: empresa, pessoa, data, quantos documentos no dia, a ordem (1 = principal),
-- o id e as batidas do documento (entrada, saída do almoço, volta, saída).
-- Em 01/12/2026: 9 dias com repetição, 22 documentos, 13 a marcar (dias com 2, 3 e 4).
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
-- PARTE 1 — MARCAR OS SOBRANDO (uma transação só)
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
            'copia', 'backup.pontos_duplicados_20261201'))
  from g
 where d.colecao = 'pontos' and d.id = g.id and g.n > 1 and g.ordem > 1;

-- 1.3 CONFERÊNCIA antes do commit (tem de dar: marcados = 13 em 01/12; restam_repetidos = 0;
--     a cópia tem 22 documentos). Se não bater, ROLLBACK.
select
  (select count(*) from public.docs where colecao = 'pontos' and data ? 'duplicadoDe') as marcados,
  (select count(*) from (select 1 from public.docs
     where colecao = 'pontos' and not (data ? 'duplicadoDe')
     group by loja, data->>'colaborador', data->>'data' having count(*) > 1) x) as restam_repetidos,
  (select count(*) from backup.pontos_duplicados_20261201) as na_copia;

commit;   -- ou rollback; se a conferência não bater

-- COMO VOLTAR ATRÁS DA PARTE 1 (tira só as duas marcas; o resto do documento não foi tocado):
--   update public.docs d
--      set data = d.data - 'duplicadoDe' - 'duplicadoMarcadoEm'
--    where d.colecao = 'pontos'
--      and d.id in (select id from backup.pontos_duplicados_20261201)
--      and d.data ? 'duplicadoDe';
-- (Se algo mais tiver mudado, a cópia guarda o documento inteiro como era em
--  backup.pontos_duplicados_20261201, coluna data.)


-- =====================================================================================
-- PARTE 2 — O ÍNDICE ÚNICO (DEPOIS da Parte 1 E da trava da batida publicada)
-- Um documento por pessoa, empresa e data, sem contar os marcados `duplicadoDe`.
-- `concurrently` não trava a tabela e NÃO pode rodar dentro de begin/commit.
-- Se acusar repetição, é porque nasceu um novo depois da Parte 1: rode o Passo 0 e a Parte 1 de novo.
-- Depois dele, se dois aparelhos baterem a ENTRADA do mesmo dia no mesmo instante, o segundo é
-- recusado pelo banco: o sistema mostra "A batida NÃO foi gravada" e a pessoa bate de novo.
-- =====================================================================================
create unique index concurrently if not exists docs_pontos_um_por_dia
    on public.docs (loja, (data->>'colaborador'), (data->>'data'))
 where colecao = 'pontos' and not (data ? 'duplicadoDe');

-- COMO VOLTAR ATRÁS DA PARTE 2:
--   drop index concurrently if exists public.docs_pontos_um_por_dia;


-- =====================================================================================
-- OBSERVAÇÃO (não é para aplicar agora): a função pedir_ajuste_ponto
-- (supabase/pedido-ajuste-ponto.sql) acrescenta o pedido no documento MAIS ANTIGO do dia e não
-- olha `duplicadoDe`. Com a regra de juntar isso não erra a conta (o pedido aprovado vira batida
-- ajustada, e ajuste vale), mas depois da Parte 1 o certo é ela pular os marcados:
--   ... and not (d.data ? 'duplicadoDe') ...  no select do documento do dia.
-- Fica para uma alteração própria, com o sim dele.
-- =====================================================================================
