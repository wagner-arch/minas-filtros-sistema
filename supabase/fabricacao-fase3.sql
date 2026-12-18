-- =====================================================================
--  ABA FABRICAÇÃO — FASE 3: AS FUNÇÕES DE BOTÃO DA BANCADA
--  Escrito em 18/12/2026 para o Oráculo conferir e aplicar.
--
--  >>> NADA AQUI FOI APLICADO NO BANCO. <<<
--  >>> NENHUMA LINHA DE TABELA EXISTENTE É INSERIDA, ALTERADA,      <<<
--  >>> DESATIVADA OU APAGADA POR ESTE ARQUIVO.                      <<<
--
--  Ele NÃO reescreve nada do supabase/fabricacao.sql, que já está
--  aplicado (18/12): só acrescenta funções novas. A regra combinada é
--  essa — mudança no que já está no banco vira arquivo novo, nunca
--  reescrita do arquivo antigo.
--
--  ---------------------------------------------------------------
--  AS DUAS REGRAS QUE MANDAM AQUI (comando dele de 18/12)
--  ---------------------------------------------------------------
--  1. NULO NUNCA LIBERA NADA. Toda checagem de permissão é escrita
--     como
--        if coalesce(public.fab_pode_xxx(...), false) is not true then
--          <recusa>
--     e toda função de permissão devolve SEMPRE verdadeiro ou falso.
--     O "is not true" recusa o falso e o nulo do mesmo jeito.
--  2. A EMPRESA É A DA ORDEM, nunca o padrão da fab_loja_atual (que
--     lê perfis.loja, a empresa de CADASTRO de quem entrou). Toda
--     função daqui RECEBE a ordem e tira a empresa de dentro dela.
--
--  COMO A TELA USA ISTO: a tela da fase 3 grava pelo caminho dela
--  (travaSalvar + gravaConf + versão da ordem conferida), como a fase
--  2. Estas funções são a MESMA conta feita DENTRO do banco, para
--  quem chamar o banco direto receber a mesma recusa. Enquanto o
--  arquivo não for aplicado, nada quebra: a tela não depende delas.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. QUEM É O TÉCNICO DA ORDEM
--    O técnico é um NOME de colaborador gravado na ordem (o mesmo
--    `tecnico` que a tela usa). Administrador entra junto, porque é
--    ele quem destrava quando o técnico falta.
-- ---------------------------------------------------------------------
create or replace function public.fab_eh_tecnico_da_ordem(p_ordem jsonb, p_nome text)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $fn$
  select coalesce(
           btrim(coalesce(p_ordem->>'tecnico','')) <> ''
           and btrim(coalesce(p_ordem->>'tecnico','')) = btrim(coalesce(p_nome,'')),
           false
         );
$fn$;

comment on function public.fab_eh_tecnico_da_ordem(jsonb, text) is
  'O nome é o técnico gravado nesta ordem? NUNCA devolve nulo. 18/12/2026.';

-- quem pode trabalhar na BANCADA desta ordem: o técnico dela ou o Administrador
create or replace function public.fab_pode_bancada(p_ordem jsonb, p_nome text)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $fn$
  select coalesce(public.fab_eh_tecnico_da_ordem(p_ordem, p_nome), false)
      or coalesce(public.fab_eh_adm(p_nome), false);
$fn$;

comment on function public.fab_pode_bancada(jsonb, text) is
  'O técnico desta ordem ou o Administrador. NUNCA devolve nulo. 18/12/2026.';

-- quem CONFERE a entrada dos seminovos: o almoxarifado DA EMPRESA DA ORDEM,
-- o Gerente e o Administrador — a mesma fab_pode_almoxarifado, com a loja da ordem.
create or replace function public.fab_pode_conferir(p_ordem jsonb, p_nome text)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $fn$
  select coalesce(
           public.fab_pode_almoxarifado(p_nome, btrim(coalesce(p_ordem->>'loja',''))),
           false
         );
$fn$;

comment on function public.fab_pode_conferir(jsonb, text) is
  'Almoxarifado da empresa DA ORDEM, Gerente e Administrador. NUNCA devolve nulo. 18/12/2026.';

-- REABRIR é só do ADMINISTRADOR (regra dele de 18/12: nem o Gerente)
create or replace function public.fab_pode_reabrir(p_ordem jsonb, p_nome text)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $fn$
  select coalesce(btrim(coalesce(p_ordem->>'situacao','')) = 'concluida', false)
     and coalesce(public.fab_eh_adm(p_nome), false);
$fn$;

comment on function public.fab_pode_reabrir(jsonb, text) is
  'Só o Administrador, e só ordem concluída. Nem o Gerente reabre. NUNCA devolve nulo. 18/12/2026.';

-- ---------------------------------------------------------------------
-- 2. A RECUSA PRONTA, EM PORTUGUÊS, PARA CADA BOTÃO DA BANCADA
--    Devolve '' quando pode seguir. É a fab_recusa_ordem (empresa,
--    ordem apagada e versão) MAIS a permissão e a etapa certa.
--    Toda checagem aqui usa o "coalesce(...) is not true".
-- ---------------------------------------------------------------------
create or replace function public.fab_recusa_bancada(
  p_ordem   jsonb,
  p_nome    text,
  p_versao  integer,
  p_acao    text
) returns text
language plpgsql
stable
set search_path = public, pg_temp
as $fn$
declare
  v_sit  text;
  v_r    text;
begin
  v_r := public.fab_recusa_ordem(p_ordem, p_nome, p_versao);
  if coalesce(v_r,'') <> '' then
    return v_r;
  end if;

  v_sit := btrim(coalesce(p_ordem->>'situacao',''));

  if p_acao in ('avaliar','rever','cor','pecas','devolver_sucata','finalizar') then
    if coalesce(public.fab_pode_bancada(p_ordem, p_nome), false) is not true then
      return 'Esta bancada não é sua: só o técnico desta ordem trabalha nela.';
    end if;
    if v_sit not in ('em_avaliacao','em_montagem') then
      return 'Esta ordem não está na bancada: nada foi alterado.';
    end if;
    return '';
  end if;

  if p_acao = 'conferir' then
    if coalesce(public.fab_pode_conferir(p_ordem, p_nome), false) is not true then
      return 'Só o almoxarifado confere a entrada dos seminovos.';
    end if;
    if v_sit <> 'aguardando_conferencia' then
      return 'Esta ordem não está esperando conferência.';
    end if;
    return '';
  end if;

  if p_acao = 'confirmar_pendencia' then
    if coalesce(public.fab_pode_conferir(p_ordem, p_nome), false) is not true then
      return 'Só o almoxarifado confirma o descarte e as devoluções.';
    end if;
    return '';
  end if;

  if p_acao = 'reabrir' then
    if coalesce(public.fab_pode_reabrir(p_ordem, p_nome), false) is not true then
      return 'Só o Administrador reabre uma ordem concluída.';
    end if;
    return '';
  end if;

  return 'Ação desconhecida: nada foi alterado.';
end
$fn$;

comment on function public.fab_recusa_bancada(jsonb, text, integer, text) is
  'Empresa, ordem apagada, versão, permissão e etapa, numa conta só. Devolve o aviso em português ou vazio. 18/12/2026.';

-- ---------------------------------------------------------------------
-- 3. A SÉRIE DE SAÍDA: OBRIGATÓRIA E ÚNICA NO SISTEMA
--    Regra dele: digitada pelo técnico, pode ser diferente da série da
--    sucata, e a ÚNICA exceção é a série que já pode repetir hoje
--    ("123456", a SERIES_REPETEM da tela). O número interno da sucata
--    (SC-AAAA-00001) NUNCA vira série de seminovo.
-- ---------------------------------------------------------------------
create or replace function public.fab_serie_norm(p_serie text)
returns text
language sql
immutable
set search_path = public, pg_temp
as $fn$
  select coalesce(upper(regexp_replace(btrim(coalesce(p_serie,'')), '[^0-9A-Za-z]', '', 'g')), '');
$fn$;

create or replace function public.fab_serie_repetivel(p_serie text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $fn$
  select coalesce(public.fab_serie_norm(p_serie) = '123456', false);
$fn$;

-- devolve '' quando a série pode ser usada, ou o aviso pronto
create or replace function public.fab_recusa_serie_saida(p_serie text, p_loja text)
returns text
language plpgsql
stable
set search_path = public, pg_temp
as $fn$
declare
  v_n   text := public.fab_serie_norm(p_serie);
  v_lj  text := coalesce(nullif(btrim(coalesce(p_loja,'')),''), 'mf');
  v_ja  text;
begin
  if v_n = '' then
    return 'Escreva a série de saída: ela é obrigatória.';
  end if;
  if upper(btrim(coalesce(p_serie,''))) like 'SC-%' then
    return 'O número interno ' || btrim(p_serie) ||
           ' é da sucata e não pode ser série de seminovo.';
  end if;
  if coalesce(public.fab_serie_repetivel(p_serie), false) then
    return '';   -- a série que já pode repetir segue a regra que existe
  end if;

  -- já cadastrada como série de algum produto DESTA empresa
  select coalesce(d.data->>'produto','') into v_ja
    from public.docs d
   where d.colecao = 'series'
     and coalesce(d.loja, 'mf') = v_lj
     and public.fab_serie_norm(d.data->>'serie') = v_n
   limit 1;
  if found then
    return 'A série ' || btrim(p_serie) || ' já está cadastrada' ||
           case when coalesce(v_ja,'') <> '' then ' em ' || v_ja else '' end || '.';
  end if;

  -- é a série de uma sucata da fabricação
  perform 1
     from public.docs d
    where d.colecao = 'usados'
      and coalesce(d.loja, 'mf') = v_lj
      and coalesce((d.data->>'fab')::boolean, false)
      and public.fab_serie_norm(d.data->>'serie') = v_n
    limit 1;
  if found then
    return 'A série ' || btrim(p_serie) || ' é de uma sucata: escolha outra para o seminovo.';
  end if;

  return '';
end
$fn$;

comment on function public.fab_recusa_serie_saida(text, text) is
  'A série de saída é obrigatória e única na empresa; SC-… é da sucata e 123456 segue a regra antiga. 18/12/2026.';

-- ---------------------------------------------------------------------
-- 4. REABRIR SÓ SE NENHUM SEMINOVO ANDOU
--    Regra dele: reabrir DESFAZ a entrada dos seminovos. Se algum já
--    foi vendido, transferido ou movimentado, BLOQUEIA com a mensagem
--    — reabrir desfaria uma entrada que já saiu.
-- ---------------------------------------------------------------------
create or replace function public.fab_recusa_reabrir(p_ordem jsonb, p_nome text)
returns text
language plpgsql
stable
set search_path = public, pg_temp
as $fn$
declare
  v_lj   text := coalesce(nullif(btrim(coalesce(p_ordem->>'loja','')),''), 'mf');
  v_it   jsonb;
  v_ser  text;
  v_sit  text;
  v_loc  text;
  v_r    text;
begin
  v_r := public.fab_recusa_bancada(p_ordem, p_nome, null, 'reabrir');
  if coalesce(v_r,'') <> '' then
    return v_r;
  end if;

  for v_it in select x from jsonb_array_elements(coalesce(p_ordem->'itens','[]'::jsonb)) x
  loop
    v_ser := public.fab_serie_norm(v_it->>'serieSaida');
    if v_ser = '' then
      continue;                      -- este aparelho não virou seminovo
    end if;
    select coalesce(d.data->>'situacao',''), coalesce(d.data->>'local','')
      into v_sit, v_loc
      from public.docs d
     where d.colecao = 'series'
       and coalesce(d.loja, 'mf') = v_lj
       and public.fab_serie_norm(d.data->>'serie') = v_ser
     limit 1;
    if found and (v_sit <> 'estoque' or v_loc <> 'empresa') then
      return 'Não dá para reabrir: o seminovo série ' || btrim(coalesce(v_it->>'serieSaida','')) ||
             ' não está mais no almoxarifado (' ||
             case when coalesce(v_sit,'') = '' then 'movimentado' else v_sit end ||
             '). Reabrir desfaria uma entrada que já saiu.';
    end if;
  end loop;

  return '';
end
$fn$;

comment on function public.fab_recusa_reabrir(jsonb, text) is
  'Bloqueia a reabertura quando algum seminovo da ordem já saiu do almoxarifado. 18/12/2026.';

-- ---------------------------------------------------------------------
-- 5. OS GRANTS
--    Tudo aqui é CONTA DE LEITURA: nenhuma função grava. Então elas
--    podem ser executadas por quem tem login (a resposta é a mesma que
--    a tela já mostra), mas nunca por `anon` nem por `public`.
-- ---------------------------------------------------------------------
revoke all on function public.fab_eh_tecnico_da_ordem(jsonb, text)        from public, anon;
revoke all on function public.fab_pode_bancada(jsonb, text)               from public, anon;
revoke all on function public.fab_pode_conferir(jsonb, text)              from public, anon;
revoke all on function public.fab_pode_reabrir(jsonb, text)               from public, anon;
revoke all on function public.fab_recusa_bancada(jsonb, text, integer, text) from public, anon;
revoke all on function public.fab_serie_norm(text)                        from public, anon;
revoke all on function public.fab_serie_repetivel(text)                   from public, anon;
revoke all on function public.fab_recusa_serie_saida(text, text)          from public, anon;
revoke all on function public.fab_recusa_reabrir(jsonb, text)             from public, anon;

grant execute on function public.fab_eh_tecnico_da_ordem(jsonb, text)        to authenticated, service_role;
grant execute on function public.fab_pode_bancada(jsonb, text)               to authenticated, service_role;
grant execute on function public.fab_pode_conferir(jsonb, text)              to authenticated, service_role;
grant execute on function public.fab_pode_reabrir(jsonb, text)               to authenticated, service_role;
grant execute on function public.fab_recusa_bancada(jsonb, text, integer, text) to authenticated, service_role;
grant execute on function public.fab_serie_norm(text)                        to authenticated, service_role;
grant execute on function public.fab_serie_repetivel(text)                   to authenticated, service_role;
grant execute on function public.fab_recusa_serie_saida(text, text)          to authenticated, service_role;
grant execute on function public.fab_recusa_reabrir(jsonb, text)             to authenticated, service_role;

-- =====================================================================
--  CONFERÊNCIAS (só leitura; rode à mão depois de aplicar)
-- =====================================================================

-- (a) nenhuma resposta de permissão sai nula, nem com ordem vazia
select public.fab_eh_tecnico_da_ordem('{}'::jsonb, 'nome que nao existe') as tec_vazio,
       public.fab_pode_bancada('{}'::jsonb, 'nome que nao existe')        as bancada_vazio,
       public.fab_pode_conferir('{}'::jsonb, 'nome que nao existe')       as confere_vazio,
       public.fab_pode_reabrir('{}'::jsonb, 'nome que nao existe')        as reabre_vazio,
       public.fab_pode_bancada(null, null)                                as tudo_nulo;
-- esperado: as cinco = false. Nenhum nulo.

-- (b) a trava do Administrador e do Gerente no reabrir, para TODOS os
--     usuários ativos: só o Administrador pode, nas duas empresas.
with gente as (
  select btrim(coalesce(x->>'nome','')) as nome
    from public.docs d,
         lateral jsonb_array_elements(coalesce(d.data->'lista','[]'::jsonb)) x
   where d.colecao = 'config' and d.id = 'usuarios'
     and coalesce((x->>'ativo')::boolean, true)
     and btrim(coalesce(x->>'nome','')) <> ''
), emp as (select * from (values ('mf'), ('wf')) as e(loja))
select g.nome,
       public.fab_perfil_de(g.nome)                            as perfil,
       e.loja,
       public.fab_pode_reabrir(
         jsonb_build_object('situacao','concluida','loja',e.loja), g.nome) as reabre,
       public.fab_pode_conferir(
         jsonb_build_object('situacao','aguardando_conferencia','loja',e.loja), g.nome) as confere
  from gente g cross join emp e
 where public.fab_pode_reabrir(
         jsonb_build_object('situacao','concluida','loja',e.loja), g.nome) is distinct from
       (public.fab_perfil_de(g.nome) = 'Administrador')
 order by 1, 3;
-- esperado: NENHUMA LINHA (reabrir = exatamente quem é Administrador).

-- (c) a série de saída: o que o banco recusa
select public.fab_recusa_serie_saida('', 'mf')               as vazia,
       public.fab_recusa_serie_saida('SC-2026-00001', 'mf')  as numero_interno,
       public.fab_recusa_serie_saida('123456', 'mf')         as repetivel,
       public.fab_recusa_serie_saida('serie-que-nao-existe-18122026', 'mf') as livre;
-- esperado: vazia e numero_interno com aviso; repetivel e livre = '' (string vazia).

-- (d) a recusa de cada botão, numa ordem de exemplo que NÃO existe no
--     banco (jsonb montado aqui, nada é lido nem gravado)
select public.fab_recusa_bancada(
         jsonb_build_object('loja','mf','situacao','em_avaliacao','versao',3),
         'nome que nao existe', 3, 'avaliar') as bancada_de_estranho,
       public.fab_recusa_bancada(
         jsonb_build_object('loja','mf','situacao','concluida','versao',3),
         'nome que nao existe', 3, 'conferir') as confere_fora_da_etapa,
       public.fab_recusa_bancada(
         jsonb_build_object('loja','mf','situacao','em_avaliacao','versao',3),
         'nome que nao existe', 9, 'avaliar') as versao_velha;
-- esperado: as três com aviso em português (nenhuma vazia).
-- Observação: no editor SQL não há colaborador logado, então a
-- minha_empresa recusa de propósito — é a mesma recusa que a (d) do
-- supabase/fabricacao.sql explica.

-- =====================================================================
--  COMO VOLTAR ATRÁS (nada depende disto, então a volta é limpa)
-- =====================================================================
--    drop function if exists public.fab_recusa_reabrir(jsonb, text);
--    drop function if exists public.fab_recusa_serie_saida(text, text);
--    drop function if exists public.fab_serie_repetivel(text);
--    drop function if exists public.fab_serie_norm(text);
--    drop function if exists public.fab_recusa_bancada(jsonb, text, integer, text);
--    drop function if exists public.fab_pode_reabrir(jsonb, text);
--    drop function if exists public.fab_pode_conferir(jsonb, text);
--    drop function if exists public.fab_pode_bancada(jsonb, text);
--    drop function if exists public.fab_eh_tecnico_da_ordem(jsonb, text);
-- Nada do supabase/fabricacao.sql é tocado pela volta.
-- =====================================================================
