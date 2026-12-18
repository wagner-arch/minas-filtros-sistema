-- =====================================================================
--  FABRICAÇÃO — O CADASTRO INICIAL, PARA RODAR À MÃO
--  Escrito em 17/12/2026. Para o Oráculo rodar, depois da cópia de
--  segurança, quando quiser.
--
--  >>> NENHUMA MIGRAÇÃO RODA ESTE ARQUIVO. <<<
--  Ele está separado de propósito (regra 0.2 do comando): a estrutura
--  vai em supabase/fabricacao.sql; o CADASTRO — a lista de motivos —
--  vem aqui, para você rodar à mão e depois ajustar pela tela.
--
--  O que ele faz: cria DOIS documentos de configuração que hoje não
--  existem. Nada mais. Nenhuma linha de produto, cliente, usuário,
--  estoque ou movimento é tocada.
--
--  ON CONFLICT DO NOTHING em tudo, de propósito: rodando duas vezes,
--  ou rodando depois de você já ter mexido nos motivos pela tela, ele
--  NÃO grava por cima do que está lá.
--
--  Os motivos abaixo são um PONTO DE PARTIDA, escritos para a
--  fabricação de seminovo e a montagem. Nenhum nome de pessoa, cliente,
--  série ou pedido aparece aqui. Depois de rodar, tudo se edita em
--  Fabricação › Configurações › Motivos da fabricação (Administrador):
--  acrescentar, desativar e mudar o texto — nada se apaga.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 0. CÓPIA DE SEGURANÇA (rode antes; se os documentos não existirem,
--    a tabela nasce vazia, que é o esperado nesta primeira vez)
-- ---------------------------------------------------------------------
create schema if not exists backup;

create table if not exists backup.fab_config_20261218 as
select d.colecao, d.id, d.loja, d.data, now() as copiado_em
  from public.docs d
 where d.colecao = 'config'
   and d.id in ('fab_motivos','wf:fab_motivos',
                'fab_valor_sucata','wf:fab_valor_sucata');
-- esperado nesta primeira vez: 0 linhas


-- ---------------------------------------------------------------------
-- 1. OS MOTIVOS DA FABRICAÇÃO, POR TIPO
--
--    CORRIGIDO EM 18/12/2026 (conferência do Oráculo): aqui estava UM
--    documento só, com id 'fab_motivos' e loja nula, dizendo-se comum
--    às duas empresas. Conferindo o banco, isso não funcionaria: no
--    adapter, só os ids da lista CONFIG_GLOBAL são comuns (usuarios,
--    tipos de atendimento, motivos de finalização, regra de série...).
--    Todo o resto da coleção 'config' é de cada empresa, com o
--    prefixo da loja — é por isso que as funções são 'funcoes' na
--    Minas Filtros e 'wf:funcoes' na WF. Do jeito anterior, a WF nunca
--    enxergaria motivo nenhum. Agora são DOIS documentos, um por
--    empresa, com a mesma lista.
--
--    Se você preferir uma lista só para as duas (acrescentou numa,
--    aparece na outra), dá para fazer — mas isso é mudança no
--    supabase/adapter.js, que é arquivo compartilhado com as outras
--    abas: é só me mandar que eu acrescento 'fab_motivos' e
--    'fab_valor_sucata' ao CONFIG_GLOBAL e publico com a versão nova
--    do adapter. Não fiz por conta própria.
--
--    Cada motivo tem um CÓDIGO FIXO (o mesmo costume do
--    config/motivos_finalizacao, v538): o texto pode mudar depois sem
--    quebrar o histórico, porque o que fica gravado no registro é o
--    código.
--
--    Os cinco tipos são os do comando:
--      recusa        o técnico recusa a ordem; o almoxarife recusa a
--                    sucata que chegou; a requisição recusada
--      cancelamento  a ordem cancelada antes de concluída
--      devolucao     sucata ou peça voltando ao almoxarifado
--      descarte      a sucata que não serve para mais nada
--      desmontagem   desfazer uma montagem (OM)
-- ---------------------------------------------------------------------
with corpo as (
select jsonb_build_object(
  'id','fab_motivos',
  'criadoEm','2026-12-17',
  'nota','Motivos da aba Fabricação, por tipo. Editável em Fabricação > Configurações. Nada se apaga: motivo que sai fica com ativo=false.',
  'tipos', jsonb_build_object(

    'recusa', jsonb_build_array(
      jsonb_build_object('cod','FREC01','texto','Bancada ocupada com outra ordem','ativo',true),
      jsonb_build_object('cod','FREC02','texto','As sucatas da ordem não conferem com o que está na bancada','ativo',true),
      jsonb_build_object('cod','FREC03','texto','O aparelho não chegou à bancada','ativo',true),
      jsonb_build_object('cod','FREC04','texto','Falta peça para começar','ativo',true),
      jsonb_build_object('cod','FREC05','texto','O prazo pedido não dá para atender','ativo',true),
      jsonb_build_object('cod','FREC06','texto','Outro motivo (explicar na observação)','ativo',true)
    ),

    'cancelamento', jsonb_build_array(
      jsonb_build_object('cod','FCAN01','texto','Ordem aberta por engano','ativo',true),
      jsonb_build_object('cod','FCAN02','texto','Sucata escolhida errada','ativo',true),
      jsonb_build_object('cod','FCAN03','texto','Troca do técnico responsável','ativo',true),
      jsonb_build_object('cod','FCAN04','texto','Peça sem previsão de chegada','ativo',true),
      jsonb_build_object('cod','FCAN05','texto','Decisão da gerência','ativo',true),
      jsonb_build_object('cod','FCAN06','texto','Outro motivo (explicar na observação)','ativo',true)
    ),

    'devolucao', jsonb_build_array(
      jsonb_build_object('cod','FDEV01','texto','Aparelho não é aproveitável','ativo',true),
      jsonb_build_object('cod','FDEV02','texto','Sobrou da ordem','ativo',true),
      jsonb_build_object('cod','FDEV03','texto','A peça não serviu neste aparelho','ativo',true),
      jsonb_build_object('cod','FDEV04','texto','Peça trocada ou com defeito','ativo',true),
      jsonb_build_object('cod','FDEV05','texto','Vai ser usado em outra ordem','ativo',true),
      jsonb_build_object('cod','FDEV06','texto','Outro motivo (explicar na observação)','ativo',true)
    ),

    'descarte', jsonb_build_array(
      jsonb_build_object('cod','FDES01','texto','Carcaça quebrada','ativo',true),
      jsonb_build_object('cod','FDES02','texto','Placa queimada','ativo',true),
      jsonb_build_object('cod','FDES03','texto','Vazamento ou corrosão sem conserto','ativo',true),
      jsonb_build_object('cod','FDES04','texto','Não existe peça de reposição','ativo',true),
      jsonb_build_object('cod','FDES05','texto','O conserto não compensa','ativo',true),
      jsonb_build_object('cod','FDES06','texto','Outro motivo (explicar na observação)','ativo',true)
    ),

    'desmontagem', jsonb_build_array(
      jsonb_build_object('cod','FDSM01','texto','Montado por engano','ativo',true),
      jsonb_build_object('cod','FDSM02','texto','Parte com defeito','ativo',true),
      jsonb_build_object('cod','FDSM03','texto','As partes vão ser vendidas separadas','ativo',true),
      jsonb_build_object('cod','FDSM04','texto','Correção de estoque autorizada','ativo',true),
      jsonb_build_object('cod','FDSM05','texto','Outro motivo (explicar na observação)','ativo',true)
    )
  )
) as d
)
insert into public.docs (colecao, id, loja, data)
select 'config', e.id, e.loja, corpo.d
  from corpo,
       (values ('fab_motivos','mf'), ('wf:fab_motivos','wf')) as e(id, loja)
on conflict (colecao, id) do nothing;


-- ---------------------------------------------------------------------
-- 2. O VALOR DA SUCATA NO CUSTO DO SEMINOVO
--
--    Padrão ZERO, que é exatamente como o custo é calculado hoje na
--    Recuperação (soma das peças; mão de obra e o valor dado ao cliente
--    na troca não entram). Deixando em zero, nada muda em relação ao
--    que já existe. O Administrador troca pela tela quando quiser.
-- ---------------------------------------------------------------------
--    Também é um por empresa, pela mesma razão do item 1.
with corpo as (
select jsonb_build_object(
  'id','fab_valor_sucata',
  'valor', 0,
  'criadoEm','2026-12-17',
  'nota','Quanto a sucata soma ao custo do seminovo. Zero = igual ao custo de hoje (só as peças).'
) as d
)
insert into public.docs (colecao, id, loja, data)
select 'config', e.id, e.loja, corpo.d
  from corpo,
       (values ('fab_valor_sucata','mf'), ('wf:fab_valor_sucata','wf')) as e(id, loja)
on conflict (colecao, id) do nothing;


-- ---------------------------------------------------------------------
-- 3. CONFERÊNCIA (só leitura)
-- ---------------------------------------------------------------------
select d.id, coalesce(d.loja,'(nulo)') as empresa,
       t.key as tipo, jsonb_array_length(t.value) as quantos
  from public.docs d,
       lateral jsonb_each(coalesce(d.data->'tipos','{}'::jsonb)) t
 where d.colecao='config' and d.id in ('fab_motivos','wf:fab_motivos')
 order by 1, 3;
-- esperado: DEZ linhas — para 'fab_motivos' (mf) e 'wf:fab_motivos'
--            (wf), as duas com cancelamento 6, descarte 6,
--            desmontagem 5, devolucao 6 e recusa 6.

select d.id, coalesce(d.loja,'(nulo)') as empresa, d.data->>'valor' as valor_da_sucata
  from public.docs d
 where d.colecao='config' and d.id in ('fab_valor_sucata','wf:fab_valor_sucata')
 order by 1;
-- esperado: fab_valor_sucata (mf) 0 e wf:fab_valor_sucata (wf) 0

-- NADA FORA DA FABRICAÇÃO FOI TOCADO: o arquivo inteiro só insere
-- documentos de config cujo id começa com 'fab_' ou 'wf:fab_'.
select count(*) as documentos_da_fabricacao
  from public.docs
 where colecao='config' and (id like 'fab\_%' or id like 'wf:fab\_%');
-- esperado: 4


-- ---------------------------------------------------------------------
-- 4. COMO VOLTAR ATRÁS
-- ---------------------------------------------------------------------
-- Os dois documentos não existiam antes, então a volta é apagá-los —
-- e só vale a pena enquanto nenhum motivo foi usado numa ordem:
--   delete from public.docs where colecao='config'
--    and id in ('fab_motivos','wf:fab_motivos',
--               'fab_valor_sucata','wf:fab_valor_sucata');
-- Tendo a cópia do item 0 com linhas (ou seja, se um dia isto for
-- rodado de novo por cima de algo), a volta é:
--   insert into public.docs (colecao,id,loja,data)
--   select colecao,id,loja,data from backup.fab_config_20261218
--   on conflict (colecao,id) do update set data = excluded.data;
-- =====================================================================
