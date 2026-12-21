-- JÁ APLICADO pelo Oráculo em 21/12/2026 — não rodar de novo
-- (cópia de segurança dele em backup.funcoes_exc100_20261221).
--
-- Exceção de comissão 100% (v716): a ação "liberarComissao100" na função Administrador
-- das duas empresas. Era para o Wagner conferir e aplicar ANTES da publicação.
-- O código da v716 só LÊ esta ação; sem ela no banco, o botão não aparece.
--
-- O que muda, exatamente:
--   documentos: public.docs, colecao = 'config', id = 'funcoes' (Minas Filtros) e id = 'wf:funcoes' (WF Filtros)
--   onde:       data.lista[] -> o item com "nome" = "Administrador" -> a lista "acoes"
--   o quê:      acrescenta o texto "liberarComissao100" no fim da lista "acoes" (se ainda não estiver)
--   nada mais:  as outras funções, as telas e as outras ações ficam como estão.
--
-- Conferido só lendo em 21/12: as duas têm 7 funções, uma só "Administrador", 23 ações, sem a nova.

begin;

-- 1) cópia de segurança (mesmo padrão de backup.usuarios_v590): um documento por empresa
insert into public.docs (colecao, id, data, loja)
select 'backup.funcoes_v714', d.id, d.data, d.loja
from public.docs d
where d.colecao = 'config' and d.id in ('funcoes', 'wf:funcoes');

-- 2) a ação entra só no Administrador e só se ainda não estiver lá (rodar duas vezes não duplica)
update public.docs d
set data = jsonb_set(d.data, '{lista}', (
  select jsonb_agg(
           case when x.f->>'nome' = 'Administrador'
                     and not (coalesce(x.f->'acoes', '[]'::jsonb) ? 'liberarComissao100')
                then jsonb_set(x.f, '{acoes}', coalesce(x.f->'acoes', '[]'::jsonb) || '["liberarComissao100"]'::jsonb)
                else x.f end
           order by x.o)
  from jsonb_array_elements(d.data->'lista') with ordinality as x(f, o)))
where d.colecao = 'config' and d.id in ('funcoes', 'wf:funcoes');

-- 3) conferência: esperado nas duas linhas -> funcoes 7, com_a_acao 1, adm_tem true, acoes_adm 24
select id,
       jsonb_array_length(data->'lista') as funcoes,
       (select count(*) from jsonb_array_elements(data->'lista') f where f->'acoes' ? 'liberarComissao100') as com_a_acao,
       (select f->'acoes' ? 'liberarComissao100' from jsonb_array_elements(data->'lista') f where f->>'nome' = 'Administrador') as adm_tem,
       (select jsonb_array_length(f->'acoes') from jsonb_array_elements(data->'lista') f where f->>'nome' = 'Administrador') as acoes_adm
from public.docs
where colecao = 'config' and id in ('funcoes', 'wf:funcoes');

commit;

-- Para desfazer (volta a lista como estava, pela cópia):
-- update public.docs d set data = b.data
-- from public.docs b
-- where b.colecao = 'backup.funcoes_v714' and b.id = d.id and d.colecao = 'config' and d.id in ('funcoes', 'wf:funcoes');
