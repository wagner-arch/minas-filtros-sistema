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
-- A NORMA DA SÉRIE É A DO SISTEMA (acerto dele, 21/12): trim + maiúsculas, nada
-- mais. É o normSerie do JS e a public.est_serie_norm do banco, que já existe
-- (supabase/requisicao-pegar.sql, 27/11). NÃO se cria outra norma aqui: apagar
-- traços e pontos faria "123-456" virar a repetível e "WF-OS3009" não casar com
-- ela mesma já gravada. A fab_serie_norm NÃO existe mais neste arquivo.
create or replace function public.fab_serie_repetivel(p_serie text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $fn$
  select coalesce(public.est_serie_norm(p_serie) = '123456', false);
$fn$;

-- SÓ PARA A CHECAGEM DO PREFIXO SC (acerto dele, 21/12): o número interno da
-- sucata é recusado mesmo escrito sem traço ou com espaço — "SC 2026 00001",
-- "SC202600001". Esta limpeza vale SÓ aqui dentro; a série continua guardada e
-- comparada pela norma do sistema.
create or replace function public.fab_ehnum_sucata(p_serie text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $fn$
  select coalesce(
    upper(regexp_replace(btrim(coalesce(p_serie,'')), '[ \-]', '', 'g'))
      ~ '^SC[0-9]{4}[0-9]+$', false);
$fn$;

comment on function public.fab_ehnum_sucata(text) is
  'Reconhece o número interno da sucata (SC-AAAA-00000) mesmo sem traço ou com espaço. 21/12/2026.';

-- devolve '' quando a série pode ser usada, ou o aviso pronto.
-- ÚNICA NO SISTEMA (acerto dele, 21/12), não só na empresa e não só no estoque:
-- series das DUAS empresas, equipamentos (aparelho instalado no cliente) das
-- duas, sucatas da fabricação e série de saída já reservada por outra ordem
-- ainda não conferida. A mensagem diz ONDE achou.
create or replace function public.fab_recusa_serie_saida(p_serie text, p_loja text)
returns text
language plpgsql
stable
set search_path = public, pg_temp
as $fn$
declare
  v_n    text := public.est_serie_norm(p_serie);
  v_lj   text := coalesce(nullif(btrim(coalesce(p_loja,'')),''), 'mf');
  v_onde text;
begin
  if v_n = '' then
    return 'Escreva a série de saída: ela é obrigatória.';
  end if;
  if coalesce(public.fab_ehnum_sucata(p_serie), false) then
    return 'O número interno ' || btrim(p_serie) ||
           ' é da sucata e não pode ser série de seminovo.';
  end if;
  if coalesce(public.fab_serie_repetivel(p_serie), false) then
    return '';   -- a série que já pode repetir segue a regra que existe
  end if;

  -- 1) já cadastrada como série de algum produto, em QUALQUER das duas empresas
  select coalesce(d.data->>'produto','') || ' · ' ||
         case when coalesce(d.loja,'mf') = 'wf' then 'WF Filtros' else 'Minas Filtros' end
    into v_onde
    from public.docs d
   where d.colecao = 'series'
     and public.est_serie_norm(d.data->>'serie') = v_n
   limit 1;
  if found then
    return 'A série ' || btrim(p_serie) || ' já está cadastrada em ' ||
           coalesce(nullif(btrim(v_onde),''), 'outro produto') || '.';
  end if;

  -- 2) é o aparelho instalado num cliente, em qualquer das duas empresas
  select coalesce(d.data->>'cliente', d.data->>'clienteNome', '')
    into v_onde
    from public.docs d
   where d.colecao = 'equipamentos'
     and coalesce((d.data->>'ativo')::boolean, true)
     and public.est_serie_norm(d.data->>'serie') = v_n
   limit 1;
  if found then
    return 'A série ' || btrim(p_serie) || ' é de um aparelho que já está com o cliente' ||
           case when coalesce(v_onde,'') <> '' then ' ' || v_onde else '' end || '.';
  end if;

  -- 3) é a série de uma sucata da fabricação (as duas empresas)
  select coalesce(d.data->>'numeroInterno', d.data->>'serie', '')
    into v_onde
    from public.docs d
   where d.colecao = 'usados'
     and coalesce((d.data->>'fab')::boolean, false)
     and public.est_serie_norm(d.data->>'serie') = v_n
   limit 1;
  if found then
    return 'A série ' || btrim(p_serie) || ' é de uma sucata' ||
           case when coalesce(v_onde,'') <> '' then ' (' || v_onde || ')' else '' end ||
           ': escolha outra para o seminovo.';
  end if;

  -- 4) outra ordem de fabricação já guardou esta série de saída e ainda não foi conferida
  select coalesce(d.data->>'numero', d.id)
    into v_onde
    from public.docs d,
         lateral jsonb_array_elements(coalesce(d.data->'itens','[]'::jsonb)) it
   where d.colecao = 'fabordens'
     and public.est_serie_norm(it->>'serieSaida') = v_n
     and coalesce((it->>'conferido')::boolean, false) is not true
   limit 1;
  if found then
    return 'A série ' || btrim(p_serie) || ' já está reservada na ordem ' ||
           coalesce(nullif(btrim(v_onde),''), 'de outro técnico') ||
           ', que ainda não foi conferida.';
  end if;

  return '';
end
$fn$;

comment on function public.fab_recusa_serie_saida(text, text) is
  'A série de saída é obrigatória e única no SISTEMA (series e equipamentos das duas empresas, sucatas e séries reservadas por outra ordem); SC-… é da sucata e 123456 segue a regra antiga. 21/12/2026.';

-- ---------------------------------------------------------------------
-- 4. REABRIR SÓ SE NENHUM SEMINOVO ANDOU — E NULO NUNCA LIBERA
--    Regra dele: reabrir DESFAZ a entrada dos seminovos. Se algum já
--    foi vendido, transferido ou movimentado, BLOQUEIA com a mensagem
--    — reabrir desfaria uma entrada que já saiu.
--    Acerto de 21/12: não achar a série também BLOQUEIA, e a série
--    procurada é a QUE ESTA ORDEM CRIOU (fabOrdemId gravado pela
--    Conferência na série e no movimento da entrada), para a 123456
--    nunca cair no aparelho de outra ordem. Além da série, nenhum
--    movimento daquele seminovo DEPOIS da entrada.
-- ---------------------------------------------------------------------
create or replace function public.fab_recusa_reabrir(p_ordem jsonb, p_nome text)
returns text
language plpgsql
stable
set search_path = public, pg_temp
as $fn$
declare
  v_lj   text := coalesce(nullif(btrim(coalesce(p_ordem->>'loja','')),''), 'mf');
  v_id   text := coalesce(p_ordem->>'id','');
  v_it   jsonb;
  v_ser  text;
  v_sit  text;
  v_loc  text;
  v_pid  text;
  v_em   text;
  v_r    text;
begin
  v_r := public.fab_recusa_bancada(p_ordem, p_nome, null, 'reabrir');
  if coalesce(v_r,'') <> '' then
    return v_r;
  end if;

  for v_it in select x from jsonb_array_elements(coalesce(p_ordem->'itens','[]'::jsonb)) x
  loop
    v_ser := public.est_serie_norm(v_it->>'serieSaida');
    if v_ser = '' or coalesce((v_it->>'conferido')::boolean, false) is not true then
      continue;    -- este aparelho não entrou no estoque: não há entrada a desfazer
    end if;

    -- a série QUE ESTA ORDEM criou, pelo vínculo que a Conferência grava
    select coalesce(d.data->>'situacao',''), coalesce(d.data->>'local',''),
           coalesce(d.data->>'produtoId','')
      into v_sit, v_loc, v_pid
      from public.docs d
     where d.colecao = 'series'
       and coalesce(d.loja, 'mf') = v_lj
       and public.est_serie_norm(d.data->>'serie') = v_ser
       and coalesce(d.data->>'fabOrdemId','') = v_id
     limit 1;

    -- NULO NUNCA LIBERA: não achei a série desta ordem, não reabro
    if not found then
      return 'Não dá para reabrir: não achei o seminovo série ' ||
             btrim(coalesce(v_it->>'serieSaida','')) ||
             ' no estoque como aparelho desta ordem. Confira a entrada antes de reabrir.';
    end if;

    if coalesce(v_sit,'') <> 'estoque' or coalesce(v_loc,'') <> 'empresa' then
      return 'Não dá para reabrir: o seminovo série ' || btrim(coalesce(v_it->>'serieSaida','')) ||
             ' não está mais no almoxarifado (' ||
             case when coalesce(v_sit,'') = '' then 'movimentado' else v_sit end ||
             '). Reabrir desfaria uma entrada que já saiu.';
    end if;

    -- e nenhum movimento daquele seminovo DEPOIS da entrada desta ordem
    select coalesce(d.data->>'em','')
      into v_em
      from public.docs d
     where d.colecao = 'movest'
       and coalesce(d.loja, 'mf') = v_lj
       and coalesce(d.data->>'fabOrdemId','') = v_id
       and coalesce(d.data->>'destino','') = 'empresa'
     order by coalesce(d.data->>'em','') desc
     limit 1;
    if not found then
      return 'Não dá para reabrir: não achei o movimento de entrada do seminovo série ' ||
             btrim(coalesce(v_it->>'serieSaida','')) || ' desta ordem.';
    end if;

    perform 1
       from public.docs d
      where d.colecao = 'movest'
        and coalesce(d.loja, 'mf') = v_lj
        and coalesce(d.data->>'produtoId','') = v_pid
        and coalesce(d.data->>'em','') > v_em
        and coalesce(d.data->>'origem','') = 'empresa'
      limit 1;
    if found then
      return 'Não dá para reabrir: o seminovo série ' || btrim(coalesce(v_it->>'serieSaida','')) ||
             ' já teve movimento no estoque depois da entrada desta ordem.';
    end if;
  end loop;

  return '';
end
$fn$;

comment on function public.fab_recusa_reabrir(jsonb, text) is
  'Bloqueia a reabertura quando a série desta ordem não é achada, quando o seminovo já saiu do almoxarifado ou quando teve movimento depois da entrada. 21/12/2026.';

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
revoke all on function public.fab_ehnum_sucata(text)                      from public, anon;
revoke all on function public.fab_serie_repetivel(text)                   from public, anon;
revoke all on function public.fab_recusa_serie_saida(text, text)          from public, anon;
revoke all on function public.fab_recusa_reabrir(jsonb, text)             from public, anon;

grant execute on function public.fab_eh_tecnico_da_ordem(jsonb, text)        to authenticated, service_role;
grant execute on function public.fab_pode_bancada(jsonb, text)               to authenticated, service_role;
grant execute on function public.fab_pode_conferir(jsonb, text)              to authenticated, service_role;
grant execute on function public.fab_pode_reabrir(jsonb, text)               to authenticated, service_role;
grant execute on function public.fab_recusa_bancada(jsonb, text, integer, text) to authenticated, service_role;
grant execute on function public.fab_ehnum_sucata(text)                      to authenticated, service_role;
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

-- (e) PONTO 1 — A NORMA DA SÉRIE É A DO SISTEMA (21/12)
--     A fab_serie_norm não existe mais: quem normaliza é a est_serie_norm,
--     que só tira espaço das pontas e passa para maiúsculas.
select public.est_serie_norm(' wf-os3009 ')           as norma_mantem_o_traco,
       public.fab_serie_repetivel('123456')           as repetivel_certa,
       public.fab_serie_repetivel('123-456')          as com_traco_nao_e_repetivel,
       public.fab_recusa_serie_saida('123-456', 'mf') as com_traco_e_conferida,
       to_regprocedure('public.fab_serie_norm(text)') as norma_velha_apagada;
-- esperado: norma_mantem_o_traco = 'WF-OS3009'; repetivel_certa = true;
--           com_traco_nao_e_repetivel = false; com_traco_e_conferida com aviso
--           ou '' conforme exista a série, nunca liberada por ser "123456";
--           norma_velha_apagada = NULL (a função antiga não está no banco).

-- (f) PONTO 2 — ÚNICA NO SISTEMA, não só na empresa e não só no estoque.
--     Para cada série que já existe em algum lugar, as DUAS empresas têm
--     de recusar. Lê só os dez primeiros casos de cada origem.
with achados as (
  select 'series'       as origem, d.data->>'serie' as serie from public.docs d
   where d.colecao = 'series' and coalesce(d.data->>'serie','') <> '' limit 10
  union all
  select 'equipamentos', d.data->>'serie' from public.docs d
   where d.colecao = 'equipamentos' and coalesce(d.data->>'serie','') <> ''
     and coalesce((d.data->>'ativo')::boolean, true) limit 10
  union all
  select 'sucata', d.data->>'serie' from public.docs d
   where d.colecao = 'usados' and coalesce((d.data->>'fab')::boolean, false)
     and coalesce(d.data->>'serie','') <> '' limit 10
)
select a.origem, a.serie,
       public.fab_recusa_serie_saida(a.serie, 'mf') as recusa_mf,
       public.fab_recusa_serie_saida(a.serie, 'wf') as recusa_wf
  from achados a
 where public.est_serie_norm(a.serie) <> '123456'
   and (coalesce(public.fab_recusa_serie_saida(a.serie, 'mf'), '') = ''
     or coalesce(public.fab_recusa_serie_saida(a.serie, 'wf'), '') = '');
-- esperado: NENHUMA LINHA. Qualquer linha aqui é uma série que o banco
-- deixaria repetir — e a mensagem tem de dizer onde ela já está.

-- (g) PONTO 3 — REABRIR: NULO NUNCA LIBERA
--     Ordem de exemplo montada aqui, com uma série que não existe: como
--     não há série DESTA ordem no estoque, tem de bloquear.
select public.fab_recusa_reabrir(
         jsonb_build_object(
           'id','ordem-que-nao-existe-21122026','loja','mf','situacao','concluida','versao',1,
           'itens', jsonb_build_array(
             jsonb_build_object('serieSaida','serie-que-nao-existe-21122026','conferido',true))),
         'nome que nao existe') as reabre_sem_serie,
       public.fab_recusa_reabrir(
         jsonb_build_object(
           'id','ordem-que-nao-existe-21122026','loja','mf','situacao','concluida','versao',1,
           'itens', jsonb_build_array(
             jsonb_build_object('serieSaida','','conferido',false))),
         'nome que nao existe') as reabre_sem_seminovo;
-- esperado: as duas com aviso em português (a permissão recusa antes, e
-- mesmo passando dela a série não achada bloqueia). Nenhuma vazia, nenhum nulo.

-- (h) PONTO 4 — O NÚMERO INTERNO DA SUCATA, escrito de qualquer jeito
select public.fab_recusa_serie_saida('SC-2026-00001', 'mf') as com_traco,
       public.fab_recusa_serie_saida('SC 2026 00001', 'mf') as com_espaco,
       public.fab_recusa_serie_saida('sc202600001',   'mf') as grudado,
       public.fab_recusa_serie_saida('SCX-2026-1',    'mf') as nao_e_numero_interno;
-- esperado: com_traco, com_espaco e grudado com o aviso do número interno;
-- nao_e_numero_interno segue a conferência normal da série (não é SC-ANO-…).

-- =====================================================================
--  COMO VOLTAR ATRÁS (nada depende disto, então a volta é limpa)
-- =====================================================================
--    drop function if exists public.fab_recusa_reabrir(jsonb, text);
--    drop function if exists public.fab_recusa_serie_saida(text, text);
--    drop function if exists public.fab_serie_repetivel(text);
--    drop function if exists public.fab_ehnum_sucata(text);
--    (a fab_serie_norm nao existe mais neste arquivo: a norma e a public.est_serie_norm,
--     que e do sistema e NAO se apaga)
--    drop function if exists public.fab_recusa_bancada(jsonb, text, integer, text);
--    drop function if exists public.fab_pode_reabrir(jsonb, text);
--    drop function if exists public.fab_pode_conferir(jsonb, text);
--    drop function if exists public.fab_pode_bancada(jsonb, text);
--    drop function if exists public.fab_eh_tecnico_da_ordem(jsonb, text);
-- Nada do supabase/fabricacao.sql é tocado pela volta.
-- =====================================================================
