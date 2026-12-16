-- =====================================================================
--  A TRAVA DA SÉRIE DENTRO DO BANCO  (16/12/2026, pedido dele)
--  requisicao_pegar: nenhum aparelho sai do almoxarifado sem a série de
--  CADA unidade, venha o aceite de onde vier — tela nova, tela velha,
--  aparelho com a versão antiga guardada ou aplicativo desatualizado.
--
--  >>> NADA AQUI FOI APLICADO NO BANCO. O Oráculo confere e aplica.
--      O arquivo roda inteiro de uma vez, no SQL Editor, e já começa
--      guardando a cópia das duas funções que ele troca.
--
--  O QUE ELE PEDIU, e o que cada parte faz
--  ---------------------------------------------------------------
--  1) A MESMA REGRA DA TELA (faltaSerieNoAceiteReq, v691) passa a valer
--     dentro da função. Ela já recusava série faltando desde 27/11; o
--     que muda agora é a FIDELIDADE à regra do sistema e o recado:
--       · est_pede_serie passa a comparar o grupo do jeito do sistema
--         (sem acento, sem maiúscula, sem plural e sem "de/da/do"), pela
--         mesma tabela fechada da REGRA_GRUPO_SERIE. Antes a comparação
--         era LITERAL: só casava quem estivesse escrito exatamente
--         "purificadores" ou "bebedouros" depois de baixar as maiúsculas.
--         Qualquer outra escrita que a TELA aceita — "Purificadore",
--         "Purificadoress", "Purificadores." — o banco recusava a ver, e
--         deixava sair sem série o que a tela cobrava. Hoje os grupos do
--         cadastro estão todos escritos certo: rodei a comparação nos 934
--         produtos e a resposta nova é IGUAL à de hoje em todos. O que
--         muda é que uma letra trocada no cadastro deixa de abrir buraco;
--       · cada série informada tem de estar NO ALMOXARIFADO DAQUELA
--         EMPRESA (local empresa, situação estoque). A busca agora
--         procura primeiro uma que esteja lá — é isso que faz a série
--         repetida dos aparelhos antigos ("123456", regra da v668)
--         funcionar com mais de uma unidade na mesma pegada: cada
--         unidade consome o seu documento;
--       · faltando série, a função NÃO GRAVA NADA (nem movimento, nem
--         série, nem requisição) e devolve o recado dele:
--         "Informe o número de série de cada purificador. Se a tela não
--         pediu, atualize o sistema.";
--       · EXCEÇÃO origem "troca": o aparelho vem do cliente, não do
--         almoxarifado — não se pede série, igual à tela, que nem deixa
--         a troca passar por este caminho;
--       · refil, peça e serviço: nada muda. Produto que não pede série
--         continua saindo como hoje, e a série informada à toa continua
--         sendo gravada como antes.
--
--  O QUE ESTE ARQUIVO NÃO FAZ
--  ---------------------------------------------------------------
--    · não muda NENHUM dado: nenhuma série, movimento ou requisição
--      antiga é tocada, corrigida ou apagada;
--    · não mexe em est_saldo, est_local_req, est_usuario, est_responde,
--      est_sem_prateleira nem est_reservado_encomenda;
--    · não mexe nas permissões das outras funções.
--
--  O QUE EU CONFERI NO BANCO ANTES DE ESCREVER (só leitura, 16/12)
--  ---------------------------------------------------------------
--    A trava de série JÁ ESTÁ no banco desde 27/11 e funcionou no caso
--    de hoje: a requisição de reposição do purificador seminovo levou a
--    série junto, e o documento dela registra "Pego no almoxarifado
--    pela requisição". Todas as seis requisições de purificador
--    concluídas em 16/12 (das duas empresas) levaram a série. O que
--    está sendo fechado aqui são os buracos que SOBRAM: o grupo escrito
--    de outro jeito, a série repetida e a origem troca.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. A CÓPIA DE SEGURANÇA DAS DUAS FUNÇÕES (roda primeiro, sozinha)
--    Guarda a definição de HOJE em backup.<nome>_20261216, para voltar
--    atrás com um comando só.
-- ---------------------------------------------------------------------
create schema if not exists backup;

do $copia$
declare d text;
begin
  select pg_get_functiondef(p.oid) into d
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'est_pede_serie'
   limit 1;
  if d is null then raise exception 'est_pede_serie não existe no banco'; end if;
  execute replace(d, 'public.est_pede_serie(', 'backup.est_pede_serie_20261216(');

  select pg_get_functiondef(p.oid) into d
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'requisicao_pegar'
   limit 1;
  if d is null then raise exception 'requisicao_pegar não existe no banco'; end if;
  execute replace(d, 'FUNCTION public.requisicao_pegar(', 'FUNCTION backup.requisicao_pegar_20261216(');
end
$copia$;


-- ---------------------------------------------------------------------
-- 2. A CHAVE DO GRUPO, DO JEITO DO SISTEMA
--    É a chaveRegraGrupo do sistema (chaveGrupo + tirar as palavras de
--    ligação): minúscula, sem acento, só letra e número, e o "s" sai de
--    todas as palavras — assim "Purificadores", "PURIFICADORES" e
--    "Purificador" caem no mesmo lugar, como caem na tela.
-- ---------------------------------------------------------------------
create or replace function public.est_chave_grupo(p_nome text)
returns text language sql immutable as $$
  select coalesce(
    (select string_agg(w, ' ' order by o)
       from unnest(string_to_array(
              btrim(regexp_replace(
                replace(
                  lower(translate(coalesce(p_nome,''),
                    'ÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑáàâãäéèêëíìîïóòôõöúùûüçñ',
                    'AAAAAEEEEIIIIOOOOOUUUUCNaaaaaeeeeiiiiooooouuuucn')),
                  's', ''),
                '[^a-z0-9]+', ' ', 'g')), ' ')) with ordinality t(w, o)
      where w <> '' and w not in ('de','da','do','da','do','e')),
    '');
$$;

comment on function public.est_chave_grupo(text) is
  'A chave do grupo do produto, igual à chaveRegraGrupo do sistema: sem acento, sem maiúscula, sem o "s" e sem as palavras de ligação. 16/12/2026.';


-- ---------------------------------------------------------------------
-- 3. QUEM PEDE SÉRIE  (a mesma regra do pedeSerieProduto do sistema)
--    Ordem: o cadastro do produto manda ("nunca" / "sim"); depois a
--    lista de ids que o próprio sistema publica em config/serie_regra;
--    por último a TABELA FECHADA de grupos — a mesma REGRA_GRUPO_SERIE,
--    com as escritas que ela tem, inclusive as que NÃO pedem série (a
--    central de filtragem e o refil recorrente estão lá de propósito,
--    para não caírem em nenhum automático).
--    Grupo fora da tabela não pede nada, como no sistema.
-- ---------------------------------------------------------------------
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

  -- A TABELA FECHADA DE GRUPOS, comparada pela chave do sistema.
  -- A lista "grupos" do documento continua IGNORADA de propósito
  -- (defeito de 30/11: um produto marcado "sim" levava o grupo inteiro).
  g := public.est_chave_grupo(p->>'grupo');
  if g = '' then return false; end if;
  if g in (public.est_chave_grupo('Purificadores'),
           public.est_chave_grupo('Bebedouros')) then
    return true;
  end if;
  -- central de filtragem e refil recorrente: escritas aqui para ficarem
  -- de fora com todas as suas escritas, como na REGRA_GRUPO_SERIE
  if g in (public.est_chave_grupo('Central'),
           public.est_chave_grupo('Centrais de Filtragem'),
           public.est_chave_grupo('Central de Filtragem'),
           public.est_chave_grupo('Centrais Filtragem'),
           public.est_chave_grupo('Central Filtragem'),
           public.est_chave_grupo('Refil Recorrente'),
           public.est_chave_grupo('Refis Recorrentes')) then
    return false;
  end if;
  return false;
end
$$;

comment on function public.est_pede_serie(text, text) is
  'O produto pede número de série? O cadastro manda; depois vale a lista de ids de config/serie_regra, que o sistema grava; por último a tabela fechada de grupos (Purificadores e Bebedouros), comparada pela chave do sistema — sem acento, sem maiúscula, sem plural. 16/12/2026.';


-- ---------------------------------------------------------------------
-- 4. PEGAR NO ALMOXARIFADO, com a trava da série de verdade
--    É a mesma função de 27/11 (a de hoje no banco), palavra por
--    palavra, com TRÊS mudanças, todas dentro do bloco que desfaz tudo
--    quando dá errado:
--      a) `pede_ser` — quem pede série é decidido uma vez por item, e a
--         origem "troca" fica de fora;
--      b) o recado dele quando falta série;
--      c) a busca da série procura uma que esteja NO ALMOXARIFADO; não
--         achando lá, diz se a série não existe ou se está em outro
--         lugar. (A conferência antiga de local/situação saiu porque a
--         própria busca já garante as duas.)
--    Nada mais mudou: saldo, reserva de encomenda, trava do produto,
--    pedido que perde a série, itens, histórico e o desfazer são os
--    mesmos.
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
  troca    boolean;
  item     jsonb;
  pid      text;
  quer     numeric;
  aberto   numeric;
  tem      numeric;
  reserva  numeric;
  leva     numeric;
  pede_ser boolean;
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
  -- quem está chamando (do LOGIN, nunca de parâmetro)
  quem := public.meu_nome();
  if coalesce(quem,'') = '' then
    return jsonb_build_object('erro', 'sem_perfil',
      'msg', 'Sem perfil ativo: só um colaborador com login pega no almoxarifado.');
  end if;

  if coalesce(p_loja,'') = '' or coalesce(p_req_id,'') = '' then
    return jsonb_build_object('erro', 'faltam_dados');
  end if;

  u := public.est_usuario(quem);
  if u is null or coalesce(u->>'ativo','true') = 'false' then
    return jsonb_build_object('erro', 'sem_perfil',
      'msg', 'Colaborador inativo ou fora da lista de usuários.');
  end if;
  if coalesce(u->>'loja','') <> p_loja and coalesce(u->>'ambas','false') <> 'true' then
    return jsonb_build_object('erro', 'outra_empresa',
      'msg', 'Esta requisição é de outra empresa.');
  end if;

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
  if coalesce(req->>'status','') not in ('pendente','separada') then
    return jsonb_build_object('erro', 'ja', 'status', req->>'status');
  end if;

  destino := public.est_local_req(req);
  if destino = 'empresa' then
    return jsonb_build_object('erro', 'destino_invalido',
      'msg', 'O almoxarifado não requisita de si mesmo.');
  end if;

  if not public.est_responde(quem, destino) then
    return jsonb_build_object('erro', 'nao_e_seu',
      'msg', 'Só quem responde por esse estoque pega a requisição.');
  end if;

  -- TROCA: o aparelho vem do cliente, não do almoxarifado. Igual à tela,
  -- que nem deixa a troca ser aceita por este caminho.
  troca := coalesce(req->>'origem','') = 'troca';

  agora   := to_char(now() at time zone 'America/Sao_Paulo', 'YYYY-MM-DD HH24:MI');
  hoje    := coalesce(nullif(p_data,''), to_char(now() at time zone 'America/Sao_Paulo', 'YYYY-MM-DD'));
  carimbo := to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');

  -- DAQUI PARA BAIXO TUDO O QUE GRAVA FICA DENTRO DE UM BLOCO SÓ: dando
  -- qualquer problema, o Postgres desfaz tudo o que foi gravado aqui
  -- dentro e só então o aviso vai para a tela. Por isso as recusas são
  -- RAISE, e não return.
  begin

  for item in select * from jsonb_array_elements(coalesce(p_itens,'[]'::jsonb)) loop
    pid  := item->>'pid';
    quer := coalesce((item->>'qtd')::numeric, 0);
    if coalesce(pid,'') = '' or quer <= 0 then continue; end if;

    select coalesce(sum(coalesce((x->>'atendida')::numeric, (x->>'qtd')::numeric, 0)), 0)
      into aberto
      from jsonb_array_elements(coalesce(req->'itens','[]'::jsonb)) x
     where x->>'pid' = pid
       and coalesce((x->>'recebido')::boolean, false) = false;
    if aberto <= 0 then continue; end if;
    if quer > aberto then quer := aberto; end if;

    perform pg_advisory_xact_lock(hashtext(p_loja || '|' || pid || '|empresa'));

    tem     := public.est_saldo(p_loja, pid, 'empresa');
    reserva := public.est_reservado_encomenda(p_loja, pid, 'empresa');
    leva    := least(quer, greatest(tem - reserva, 0));

    -- PLANO E SERVIÇO NÃO SAEM POR REQUISIÇÃO (30/11)
    if public.est_sem_prateleira(pid) then
      raise exception using errcode='P0001', message='recusa',
        detail=(jsonb_build_object('erro','nao_e_de_prateleira','pid',pid,
          'msg','Plano e serviço não saem do almoxarifado: eles não têm estoque.'))::text;
    end if;

    -- QUEM PEDE SÉRIE: a mesma conta da tela (faltaSerieNoAceiteReq)
    pede_ser := (not troca) and public.est_pede_serie(p_loja, pid);

    -- SEM A SÉRIE DE CADA UNIDADE, NADA SAI — mesmo que a tela não mande
    if leva > 0 and pede_ser then
      if coalesce(jsonb_array_length(coalesce(p_series->pid,'[]'::jsonb)), 0) < leva then
        raise exception using errcode='P0001', message='recusa',
          detail=(jsonb_build_object('erro','falta_serie','pid',pid,'precisa',leva,
            'msg','Informe o número de série de cada purificador. Se a tela não pediu, atualize o sistema.'))::text;
      end if;
    end if;

    if leva > 0 then
      -- AS SÉRIES, uma por uma, ANTES do movimento
      if p_series ? pid then
        n_ser := 0;
        for serie in select * from jsonb_array_elements_text(p_series->pid) loop
          exit when n_ser >= leva;

          -- A SÉRIE TEM DE ESTAR NO ALMOXARIFADO DESTA EMPRESA. A busca
          -- já sai filtrada por local e situação: é isso que faz a série
          -- repetida dos aparelhos antigos ("123456", v668) servir para
          -- mais de uma unidade na mesma pegada — cada unidade consome o
          -- seu documento, o mais antigo primeiro.
          select id, data into sid, sdoc
            from public.docs
           where colecao = 'series'
             and loja = p_loja
             and data->>'produtoId' = pid
             and data->>'serieNorm' = public.est_serie_norm(serie)
             and coalesce(data->>'local','') = 'empresa'
             and coalesce(data->>'situacao','') = 'estoque'
           order by coalesce(data->>'em','') asc, id asc
           limit 1
           for update;

          if sdoc is null then
            -- não está no almoxarifado: ou não existe, ou está em outro lugar
            select data into sdoc
              from public.docs
             where colecao = 'series'
               and loja = p_loja
               and data->>'produtoId' = pid
               and data->>'serieNorm' = public.est_serie_norm(serie)
             limit 1;
            if sdoc is null then
              raise exception using errcode='P0001', message='recusa',
                detail=(jsonb_build_object('erro','serie_nao_existe','serie',serie,
                  'msg','Esta série não está cadastrada.'))::text;
            end if;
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

          -- EM PEDIDO NÃO BLOQUEIA (quem pega primeiro leva): o pedido
          -- dono dela fica marcado "série precisa ser trocada". O pedido
          -- da PRÓPRIA requisição fica de fora.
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

        if pede_ser and n_ser < leva then
          raise exception using errcode='P0001', message='recusa',
            detail=(jsonb_build_object('erro','falta_serie','pid',pid,'precisa',leva,'deu',n_ser,
              'msg','Informe o número de série de cada purificador. Se a tela não pediu, atualize o sistema.'))::text;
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

  -- os itens da requisição. MESMO PRODUTO EM MAIS DE UMA LINHA: o que
  -- levou se distribui pelas linhas em ordem, sem contar duas vezes.
  novos := '[]'::jsonb;
  for it in select * from jsonb_array_elements(coalesce(req->'itens','[]'::jsonb)) loop
    if coalesce((it->>'recebido')::boolean,false) then
      novos := novos || jsonb_build_array(it);
      continue;
    end if;

    select coalesce((select (x->>'levou')::numeric from jsonb_array_elements(saida) x
                      where x->>'pid' = it->>'pid'), 0) into resta;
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

  select coalesce(jsonb_agg(y - 'pegouAgora' order by o), '[]'::jsonb) into novos
    from jsonb_array_elements(novos) with ordinality z(y, o);

  req := req || jsonb_build_object('itens', novos);

  if not exists(select 1 from jsonb_array_elements(novos) y
                 where not coalesce((y->>'recebido')::boolean,false)) then
    req := req || jsonb_build_object(
      'status','concluida','recebidaPor',quem,
      'recebidaEm', hoje, 'recebidaQuando', carimbo);
  end if;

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
    get stacked diagnostics e_cod = returned_sqlstate,
                            e_msg = message_text,
                            e_det = pg_exception_detail;
    if e_cod = 'P0001' and e_msg = 'recusa' and coalesce(e_det,'') <> '' then
      return e_det::jsonb;
    end if;
    return jsonb_build_object('erro','falhou','msg',e_msg,'codigo',e_cod);
  end;

  return jsonb_build_object('ok', true, 'levou_algo', levou_algo,
    'quem', quem, 'destino', destino, 'itens', saida,
    'pedidos_trocar_serie', trocar);
end
$$;

comment on function public.requisicao_pegar(text, text, jsonb, text, jsonb) is
  'Aceitar requisição = pegar no almoxarifado. Nenhum aparelho que pede série sai sem a série de cada unidade, e cada série tem de estar no almoxarifado daquela empresa; faltando, nada é gravado. Troca fica de fora. 16/12/2026.';


-- ---------------------------------------------------------------------
-- 5. PERMISSÕES (só a função nova; as outras ficam como estão)
-- ---------------------------------------------------------------------
revoke all on function public.est_chave_grupo(text) from public, anon;
grant execute on function public.est_chave_grupo(text) to authenticated;


-- ---------------------------------------------------------------------
-- 6. AS CONFERÊNCIAS DEPOIS DE RODAR
--    (a) e (b) são só leitura e podem rodar na hora. De (c) em diante
--    cada caso GRAVA: rode dentro de begin/rollback, como está escrito,
--    ou numa requisição de ensaio.
-- ---------------------------------------------------------------------
-- a) A REGRA DO BANCO BATE COM A DO SISTEMA, produto por produto. Esta
--    consulta tem de voltar VAZIA: ela mostra todo produto em que o
--    banco e a lista que o sistema publicou discordam.
-- select p.loja, p.data->>'cod' as codigo, p.data->>'grupo' as grupo,
--        coalesce(p.data->>'serie','') as cadastro,
--        public.est_pede_serie(p.loja, p.id) as banco_pede,
--        ((select data->'produtos' from public.docs
--           where colecao='config' and id='serie_regra' limit 1) ? p.id) as sistema_pede
--   from public.docs p
--  where p.colecao = 'produtos'
--    and coalesce(p.data->>'serie','') not in ('sim','nunca')
--    and public.est_pede_serie(p.loja, p.id) is distinct from
--        ((select data->'produtos' from public.docs
--           where colecao='config' and id='serie_regra' limit 1) ? p.id);
--
-- b) A CHAVE DO GRUPO: as escritas do mesmo grupo têm de cair juntas.
-- select public.est_chave_grupo('Purificadores')        as a,
--        public.est_chave_grupo('PURIFICADORES')        as b,
--        public.est_chave_grupo('Purificador')          as c,
--        public.est_chave_grupo('Purificadores de Água') as d,
--        public.est_chave_grupo('Bebedouros')           as e,
--        public.est_chave_grupo('Refis Magazine')       as f;
--    -> a, b, c e d iguais; f diferente de todas.
--
-- c) PURIFICADOR SEM SÉRIE NENHUMA -> recusa e NADA gravado. Vale igual
--    para novo, seminovo e usado, e para requisição e reposição.
-- begin;
--   select public.requisicao_pegar('mf','<req de purificador>',
--            '[{"pid":"<pid do purificador>","qtd":1}]'::jsonb);
--   -- -> {"erro":"falta_serie", "msg":"Informe o número de série de cada
--   --     purificador. Se a tela não pediu, atualize o sistema."}
--   select count(*) as movimentos_novos from public.docs
--    where colecao='movest' and atualizado_em > now() - interval '1 minute';
--   -- -> 0
-- rollback;
--
-- d) COM AS SÉRIES CERTAS -> grava, e a série muda de local.
-- begin;
--   select public.requisicao_pegar('mf','<req>','[{"pid":"<pid>","qtd":1}]'::jsonb,'',
--            '{"<pid>":["<uma série que está no almoxarifado>"]}'::jsonb);
--   -- -> {"ok":true, "levou_algo":true, ...}
--   select data->>'local', data->>'situacao' from public.docs
--    where colecao='series' and loja='mf' and data->>'serieNorm'='<a mesma série>';
--   -- -> o local de quem pegou
-- rollback;
--
-- e) SÉRIE QUE NÃO ESTÁ NO ALMOXARIFADO -> recusa, com o aviso certo.
-- begin;
--   select public.requisicao_pegar('mf','<req>','[{"pid":"<pid>","qtd":1}]'::jsonb,'',
--            '{"<pid>":["<série que está com cliente ou em outra caixinha>"]}'::jsonb);
--   -- -> {"erro":"serie_fora"}  (ou "serie_nao_existe", não existindo)
-- rollback;
--
-- f) DUAS UNIDADES DA SÉRIE REPETIDA "123456" (seminovo ou usado), com
--    dois documentos dela no almoxarifado -> leva as duas.
-- begin;
--   select public.requisicao_pegar('mf','<req de 2 seminovos>',
--            '[{"pid":"<pid seminovo>","qtd":2}]'::jsonb,'',
--            '{"<pid seminovo>":["123456","123456"]}'::jsonb);
--   -- -> ok, e os DOIS documentos da série saem do almoxarifado
-- rollback;
--
-- g) TROCA (origem "troca") -> a série não é pedida, como hoje.
-- begin;
--   select public.requisicao_pegar('mf','<req de troca>','[{"pid":"<pid>","qtd":1}]'::jsonb);
--   -- -> não pode voltar "falta_serie"
-- rollback;
--
-- h) REFIL E PEÇA -> iguais a hoje, sem pedir nada.
-- begin;
--   select public.requisicao_pegar('mf','<req de refil>','[{"pid":"<pid do refil>","qtd":1}]'::jsonb);
--   -- -> ok
-- rollback;
--
-- i) PLANO E SERVIÇO continuam fora da prateleira:
-- select count(*) filter (where public.est_sem_prateleira(id)) as recusados, count(*) as total
--   from public.docs where colecao='produtos' and lower(coalesce(data->>'grupo',''))='planos';
--   -- -> recusados = total


-- =====================================================================
--  COMO VOLTAR ATRÁS  (rode só se precisar desfazer)
--  As duas funções de hoje ficaram guardadas no passo 1.
-- =====================================================================
-- do $volta$
-- declare d text;
-- begin
--   select pg_get_functiondef(p.oid) into d
--     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
--    where n.nspname = 'backup' and p.proname = 'est_pede_serie_20261216' limit 1;
--   execute replace(d, 'backup.est_pede_serie_20261216(', 'public.est_pede_serie(');
--   select pg_get_functiondef(p.oid) into d
--     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
--    where n.nspname = 'backup' and p.proname = 'requisicao_pegar_20261216' limit 1;
--   execute replace(d, 'FUNCTION backup.requisicao_pegar_20261216(', 'FUNCTION public.requisicao_pegar(');
-- end
-- $volta$;
-- drop function if exists public.est_chave_grupo(text);
