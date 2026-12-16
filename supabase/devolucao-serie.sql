-- =====================================================================
--  A SÉRIE DA DEVOLUÇÃO AO ALMOXARIFADO, DENTRO DO BANCO  (16/12/2026)
--  devolucao_receber: nenhum aparelho volta ao almoxarifado sem a série
--  de CADA unidade, e o banco NUNCA escolhe a série sozinho.
--
--  >>> NADA AQUI FOI APLICADO NO BANCO. O Oráculo confere e aplica.
--      O arquivo roda inteiro de uma vez, no SQL Editor.
--
--  O QUE ELE PEDIU (16/12), e o que cada parte faz
--  ---------------------------------------------------------------
--  O defeito: a devolução JÁ levava uma série — mas quem escolhia era o
--  sistema. A tela pegava as séries daquele produto no estoque de quem
--  devolvia, punha as livres na frente e levava as primeiras da fila.
--  Ninguém dizia QUAL aparelho estava na mão. Resultado do caso dele: a
--  série do aparelho entregue ficou no estoque de quem devolveu, outra
--  série foi para o almoxarifado, e a requisição de quem ia instalar não
--  achava a série certa.
--
--  A REGRA (dele), agora também aqui dentro:
--    · produto que controla série (purificador novo, seminovo e usado,
--      pela MESMA est_pede_serie da requisição) só é recebido com a série
--      de CADA unidade. Faltando, a função não grava NADA — nem
--      movimento, nem série, nem a requisição — e devolve o recado dele:
--      "Informe o número de série de cada purificador devolvido. Se a
--      tela não pediu, atualize o sistema.";
--    · cada série informada tem de estar NO ESTOQUE DE QUEM DEVOLVE
--      (local = o estoque dele, situação estoque). Não estando, a função
--      diz qual é o caso: não cadastrada, ou está em outro lugar;
--    · a função NÃO ESCOLHE SÉRIE SOZINHA: ela só confere e move as que
--      vieram. Mapa de séries vazio em produto que pede série é recusa,
--      nunca "pego a primeira da fila";
--    · a série repetida dos aparelhos antigos ("123456", regra da v668)
--      continua valendo: a busca já sai filtrada pelo estoque de quem
--      devolve, a mais antiga primeiro, então cada unidade consome o SEU
--      documento;
--    · refil, peça e serviço: nada é pedido;
--    · o histórico da série fica com quem devolveu, quem recebeu e a
--      data, e o da requisição também.
--
--  O QUE ESTE ARQUIVO NÃO FAZ
--  ---------------------------------------------------------------
--    · não muda NENHUM dado: nenhuma série, movimento ou devolução
--      antiga é tocada, corrigida ou apagada. Devolução já concluída
--      continua como está (regra 8 dele);
--    · não mexe em est_pede_serie, est_saldo, est_local_req, est_usuario,
--      est_responde, est_serie_norm nem em requisicao_pegar. A melhoria
--      da est_pede_serie está no OUTRO arquivo
--      (supabase/requisicao-serie-trava.sql) e os dois são independentes:
--      tanto faz qual seja aplicado primeiro;
--    · não mexe nas permissões das outras funções.
--
--  CÓPIA DE SEGURANÇA
--  ---------------------------------------------------------------
--    devolucao_receber NÃO EXISTE no banco: até hoje o aceite da
--    devolução é gravado pela tela, documento a documento (nenhuma
--    função do banco cuida dele — conferido em 16/12 na pg_proc). Não há,
--    portanto, definição anterior para copiar. Mesmo assim o bloco
--    abaixo guarda a definição que existir, para o caso de este arquivo
--    ser rodado uma segunda vez depois de alguma correção.
--
--  COMO A TELA SE COMPORTA ANTES DE ISTO SER APLICADO
--  ---------------------------------------------------------------
--    A v697 já cobra a série na tela, nos dois momentos (pedido e
--    aceite). Enquanto a função não existir, a chamada volta com
--    "semFuncao" e o sistema grava pelo caminho da tela, com a mesma
--    conta e a mesma escrituração — sem erro e sem banner. Aplicada a
--    função, a gravação inteira passa a ser uma transação só do banco.
-- =====================================================================

create schema if not exists backup;

do $copia$
declare d text;
begin
  select pg_get_functiondef(p.oid) into d
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'devolucao_receber'
   limit 1;
  if d is null then
    raise notice 'devolucao_receber ainda nao existe: nada a copiar (esperado na primeira vez).';
  else
    execute replace(d, 'FUNCTION public.devolucao_receber',
                       'FUNCTION backup.devolucao_receber_20261216');
    raise notice 'copia guardada em backup.devolucao_receber_20261216';
  end if;
end
$copia$;


-- ---------------------------------------------------------------------
--  A FUNÇÃO
-- ---------------------------------------------------------------------
create or replace function public.devolucao_receber(
  p_loja     text,
  p_req_id   text,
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
  origem   text;
  dono     text;
  item     jsonb;
  pid      text;
  quer     numeric;
  tem      numeric;
  pede_ser boolean;
  saida    jsonb := '[]'::jsonb;
  veio_algo boolean := false;
  novos    jsonb;
  it       jsonb;
  serie    text;
  sdoc     jsonb;
  sid      text;
  n_ser    int;
  movid    text;
  agora    text;
  hoje     text;
  carimbo  text;
  e_cod    text;
  e_msg    text;
  e_det    text;
begin
  -- quem está recebendo (do LOGIN, nunca de parâmetro)
  quem := public.meu_nome();
  if coalesce(quem,'') = '' then
    return jsonb_build_object('erro', 'sem_perfil',
      'msg', 'Sem perfil ativo: só um colaborador com login recebe a devolução.');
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
      'msg', 'Esta devolução é de outra empresa.');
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
  if coalesce(req->>'tipo','') <> 'devolucao' then
    return jsonb_build_object('erro', 'nao_e_devolucao');
  end if;
  if coalesce(req->>'status','') <> 'pendente' then
    return jsonb_build_object('erro', 'ja', 'status', req->>'status');
  end if;

  origem := public.est_local_req(req);
  if origem = 'empresa' then
    return jsonb_build_object('erro', 'origem_invalida',
      'msg', 'O almoxarifado não devolve para si mesmo.');
  end if;

  -- quem recebe é o almoxarifado (a mesma conta do podeConferir da tela:
  -- quem responde pelo estoque 'empresa')
  if not public.est_responde(quem, 'empresa') then
    return jsonb_build_object('erro', 'nao_e_seu',
      'msg', 'Só o almoxarifado recebe devolução.');
  end if;

  dono    := coalesce(nullif(req->>'colaborador',''), origem);
  agora   := to_char(now() at time zone 'America/Sao_Paulo', 'YYYY-MM-DD HH24:MI');
  hoje    := coalesce(nullif(p_data,''), to_char(now() at time zone 'America/Sao_Paulo', 'YYYY-MM-DD'));
  carimbo := to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');

  -- DAQUI PARA BAIXO TUDO O QUE GRAVA FICA DENTRO DE UM BLOCO SÓ: dando
  -- qualquer problema, o Postgres desfaz tudo o que foi gravado aqui
  -- dentro e só então o aviso vai para a tela. Por isso as recusas são
  -- RAISE, e não return.
  begin

  for item in select * from jsonb_array_elements(coalesce(req->'itens','[]'::jsonb)) loop
    pid  := item->>'pid';
    quer := coalesce((item->>'atendida')::numeric, (item->>'qtd')::numeric, 0);
    if coalesce(pid,'') = '' or quer <= 0 then continue; end if;
    if coalesce((item->>'recebido')::boolean, false) then continue; end if;

    perform pg_advisory_xact_lock(hashtext(p_loja || '|' || pid || '|' || origem));

    -- O SALDO DE QUEM DEVOLVE: nada fica negativo
    tem := public.est_saldo(p_loja, pid, origem);
    if quer > tem then
      raise exception using errcode='P0001', message='recusa',
        detail=(jsonb_build_object('erro','sem_saldo','pid',pid,'devolvendo',quer,'tem',greatest(tem,0),
          'msg','O estoque de quem devolve não tem mais essa quantidade. Nada foi lançado.'))::text;
    end if;

    -- QUEM PEDE SÉRIE: a mesma conta da requisição e da tela
    pede_ser := public.est_pede_serie(p_loja, pid);

    -- SEM A SÉRIE DE CADA UNIDADE, NADA ENTRA — mesmo que a tela não mande
    if pede_ser then
      if coalesce(jsonb_array_length(coalesce(p_series->pid,'[]'::jsonb)), 0) < quer then
        raise exception using errcode='P0001', message='recusa',
          detail=(jsonb_build_object('erro','falta_serie','pid',pid,'precisa',quer,
            'msg','Informe o número de série de cada purificador devolvido. Se a tela não pediu, atualize o sistema.'))::text;
      end if;
    end if;

    -- AS SÉRIES, uma por uma, ANTES do movimento. A função NÃO escolhe
    -- nenhuma: ela só confere e move as que vieram da tela.
    if p_series ? pid then
      n_ser := 0;
      for serie in select * from jsonb_array_elements_text(p_series->pid) loop
        exit when n_ser >= quer;

        -- A SÉRIE TEM DE ESTAR NO ESTOQUE DE QUEM DEVOLVE. A busca já sai
        -- filtrada por local e situação: é isso que faz a série repetida
        -- dos aparelhos antigos ("123456", v668) servir para mais de uma
        -- unidade na mesma devolução — cada unidade consome o seu
        -- documento, o mais antigo primeiro.
        select id, data into sid, sdoc
          from public.docs
         where colecao = 'series'
           and loja = p_loja
           and data->>'produtoId' = pid
           and data->>'serieNorm' = public.est_serie_norm(serie)
           and coalesce(data->>'local','') = origem
           and coalesce(data->>'situacao','') = 'estoque'
         order by coalesce(data->>'em','') asc, id asc
         limit 1
         for update;

        if sdoc is null then
          -- não está com quem devolve: ou não existe, ou está em outro lugar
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
              'msg','Esta série não está no estoque de quem devolve.'))::text;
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

        -- e a série volta para o almoxarifado
        update public.docs
           set data = (sdoc - 'reservada') || jsonb_build_object(
                 'local',    'empresa',
                 'situacao', 'estoque',
                 'em',       carimbo,
                 'por',      quem,
                 'historico', coalesce(sdoc->'historico','[]'::jsonb) ||
                   jsonb_build_array(jsonb_build_object(
                     'quando', hoje, 'por', quem,
                     'texto',  'Devolvido ao almoxarifado por ' || dono ||
                               ' — recebido por ' || quem))),
               atualizado_em = now()
         where colecao = 'series' and id = sid;
        n_ser := n_ser + 1;
      end loop;

      if pede_ser and n_ser < quer then
        raise exception using errcode='P0001', message='recusa',
          detail=(jsonb_build_object('erro','falta_serie','pid',pid,'precisa',quer,'deu',n_ser,
            'msg','Informe o número de série de cada purificador devolvido. Se a tela não pediu, atualize o sistema.'))::text;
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
              'qtd',       quer,
              'origem',    origem,
              'destino',   'empresa',
              'doc',       'Devolução',
              'obs',       coalesce(req->>'obs',''),
              'centroId',  '',
              'data',      hoje,
              'por',       quem,
              'em',        carimbo));
    veio_algo := true;

    saida := saida || jsonb_build_array(jsonb_build_object(
      'pid', pid, 'veio', quer, 'saldo', tem));
  end loop;

  if not veio_algo then
    raise exception using errcode='P0001', message='recusa',
      detail=(jsonb_build_object('erro','nada_a_receber',
        'msg','Esta devolução não tem item nenhum para receber.'))::text;
  end if;

  -- os itens ficam marcados recebidos, e a devolução fecha
  novos := '[]'::jsonb;
  for it in select * from jsonb_array_elements(coalesce(req->'itens','[]'::jsonb)) loop
    if coalesce((it->>'recebido')::boolean,false) then
      novos := novos || jsonb_build_array(it);
    else
      novos := novos || jsonb_build_array(it || jsonb_build_object(
        'recebido', true, 'recebidoEm', hoje, 'recebidoPor', quem));
    end if;
  end loop;

  req := req || jsonb_build_object(
    'itens', novos,
    'status', 'concluida',
    'recebidaPor', quem,
    'recebidaEm', hoje,
    'recebidaQuando', carimbo,
    'seriesRec', coalesce(p_series,'{}'::jsonb),
    'seriesRecPor', quem,
    'seriesRecEm', agora,
    'historico', coalesce(req->'historico','[]'::jsonb) ||
      jsonb_build_array(jsonb_build_object(
        'quando', agora, 'por', quem,
        'texto', 'Devolução recebida no almoxarifado')));

  update public.docs
     set data = req, atualizado_em = now()
   where colecao = 'requisicoes' and id = p_req_id;

  exception when others then
    get stacked diagnostics e_cod = returned_sqlstate,
                            e_msg = message_text,
                            e_det = pg_exception_detail;
    if e_cod = 'P0001' and e_msg = 'recusa' and coalesce(e_det,'') <> '' then
      return e_det::jsonb;
    end if;
    return jsonb_build_object('erro','falhou','msg',e_msg,'codigo',e_cod);
  end;

  return jsonb_build_object('ok', true, 'quem', quem, 'origem', origem,
    'itens', saida);
end
$$;

-- quem pode chamar: o mesmo de sempre (a função confere o login por dentro)
revoke all on function public.devolucao_receber(text, text, text, jsonb) from public, anon;
grant execute on function public.devolucao_receber(text, text, text, jsonb) to authenticated;


-- =====================================================================
--  CONFERÊNCIAS (rodar uma por vez, cada uma dentro de begin/rollback —
--  assim NADA fica gravado). Trocar <REQ> pelo id de uma devolução
--  pendente de ensaio e <SERIE> por uma série do estoque de quem devolve.
-- =====================================================================
-- (a) a função existe e está com a assinatura certa
--     select proname, pg_get_function_identity_arguments(oid)
--       from pg_proc where proname = 'devolucao_receber';
--
-- (b) SEM SÉRIE, NADA GRAVA (o caso dele):
--     begin;
--       select public.devolucao_receber('mf', '<REQ>', '2026-12-16', '{}'::jsonb);
--       -- esperado: {"erro":"falta_serie", ... "msg":"Informe o número de
--       --            série de cada purificador devolvido. ..."}
--       select count(*) from public.docs
--        where colecao = 'movest' and data->>'por' = public.meu_nome()
--          and coalesce(data->>'em','') > '2026-12-16';   -- esperado: 0
--     rollback;
--
-- (c) SÉRIE QUE NÃO ESTÁ COM QUEM DEVOLVE: recusa, e nada grava
--     begin;
--       select public.devolucao_receber('mf', '<REQ>', '2026-12-16',
--              jsonb_build_object('<PID>', jsonb_build_array('NAO-EXISTE-1')));
--       -- esperado: {"erro":"serie_nao_existe", ...}
--     rollback;
--
-- (d) COM A SÉRIE CERTA: grava o movimento, a série muda de local e a
--     devolução fecha
--     begin;
--       select public.devolucao_receber('mf', '<REQ>', '2026-12-16',
--              jsonb_build_object('<PID>', jsonb_build_array('<SERIE>')));
--       -- esperado: {"ok":true, ...}
--       select data->>'local', data->>'situacao', data->'historico'
--         from public.docs
--        where colecao = 'series' and loja = 'mf'
--          and data->>'serieNorm' = public.est_serie_norm('<SERIE>');
--       -- esperado: empresa / estoque / última linha "Devolvido ao
--       --           almoxarifado por <quem devolveu> — recebido por <quem>"
--       select data->>'status', data->>'recebidaPor' from public.docs
--        where colecao = 'requisicoes' and id = '<REQ>';   -- concluida
--     rollback;
--
-- (e) REFIL E PEÇA: passam sem série nenhuma
--     begin;
--       select public.devolucao_receber('mf', '<REQ_DE_REFIL>', '2026-12-16', '{}'::jsonb);
--       -- esperado: {"ok":true, ...}
--     rollback;
--
-- (f) A SÉRIE REPETIDA "123456" EM SEMINOVO, DUAS UNIDADES: passa, desde
--     que existam dois documentos dela no estoque de quem devolve
--     begin;
--       select public.devolucao_receber('mf', '<REQ_2_SEMINOVOS>', '2026-12-16',
--              jsonb_build_object('<PID>', jsonb_build_array('123456','123456')));
--       -- esperado: {"ok":true, ...} e DOIS documentos de série em 'empresa'
--     rollback;
--
-- (g) A FUNÇÃO NUNCA ESCOLHE SOZINHA: com o mapa vazio num purificador,
--     nenhuma série muda de local (é a conferência (b), olhando as séries)
--     begin;
--       select public.devolucao_receber('mf', '<REQ>', '2026-12-16', '{}'::jsonb);
--       select count(*) from public.docs
--        where colecao = 'series' and loja = 'mf'
--          and data->>'produtoId' = '<PID>'
--          and coalesce(data->>'local','') = 'empresa'
--          and coalesce(data->>'em','') > '2026-12-16';   -- esperado: 0
--     rollback;
--
-- (h) QUEM NÃO É DO ALMOXARIFADO NÃO RECEBE (rodar como um vendedor):
--     esperado {"erro":"nao_e_seu","msg":"Só o almoxarifado recebe devolução."}
--
-- (i) DEVOLUÇÃO JÁ RECEBIDA: {"erro":"ja","status":"concluida"} e nada grava.


-- =====================================================================
--  COMO VOLTAR ATRÁS
-- =====================================================================
--  A função é NOVA: desfazer é apagá-la. A tela volta sozinha a gravar
--  pelo caminho dela (a chamada passa a responder "semFuncao"), com a
--  mesma conta e a mesma escrituração — e a cobrança da série na tela
--  continua valendo.
--
--    drop function if exists public.devolucao_receber(text, text, text, jsonb);
--
--  Tendo sido rodado uma segunda vez (com a cópia guardada), para voltar
--  à versão anterior:
--
--    do $volta$
--    declare d text;
--    begin
--      select pg_get_functiondef(p.oid) into d
--        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
--       where n.nspname = 'backup' and p.proname = 'devolucao_receber_20261216'
--       limit 1;
--      if d is null then
--        raise exception 'nao ha copia de devolucao_receber em backup';
--      end if;
--      execute replace(d, 'FUNCTION backup.devolucao_receber_20261216',
--                         'FUNCTION public.devolucao_receber');
--    end
--    $volta$;
