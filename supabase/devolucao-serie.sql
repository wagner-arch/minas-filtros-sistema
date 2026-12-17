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
--  O AJUSTE DE 17/12 (a troca na conferência não pode se perder)
--  ---------------------------------------------------------------
--  Na conferência da v697 ele viu que, com a função aplicada, o histórico
--  da devolução sairia só "Devolução recebida no almoxarifado": a frase
--  da TROCA (o almoxarifado recebeu uma série diferente da que quem
--  devolveu escolheu) existia apenas no caminho da tela. O estoque ficava
--  certo, mas sumia o rastro de que o aparelho pedido era um e o que
--  chegou foi outro — e foi esse tipo de troca que gerou a confusão. A
--  função passa então a fazer a MESMA conta da tela (a contaTrocaDev) e a
--  escrever as MESMAS frases:
--    · no histórico da devolução: "Devolução recebida no almoxarifado —
--      série trocada na conferência: <cód · nome>: pedida A, B, recebida
--      C, D", itens separados por " · " e "nenhuma" quando vazio;
--    · no histórico de CADA série recebida que não estava entre as
--      pedidas: " — série trocada na conferência (pedida <as pedidas que
--      não vieram>)", emendado na linha "Devolvido ao almoxarifado
--      por ... — recebido por ...";
--    · lista COM REPETIÇÃO: a série repetida dos aparelhos antigos
--      ("123456") em duas unidades NÃO vira troca falsa;
--    · devolução sem série pedida (de antes da v697): não há troca a
--      registrar, igual à tela;
--    · erro na conta da troca NÃO bloqueia o recebimento e não grava pela
--      metade: grava sem a frase e devolve 'trocaNaoConferida': true, e a
--      tela mostra um aviso discreto para o almoxarifado conferir.
--  O código e o nome do item saem da est_cod_nome_item, que é a mesma
--  conta do codNomeItem/prodAtualItem da tela (produto juntado na limpeza
--  incluído) — é o que faz a frase sair igual caractere por caractere.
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
--    ser rodado uma segunda vez depois de alguma correção. O mesmo vale
--    para a est_cod_nome_item, que também nasce aqui.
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

  select pg_get_functiondef(p.oid) into d
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'est_cod_nome_item'
   limit 1;
  if d is null then
    raise notice 'est_cod_nome_item ainda nao existe: nada a copiar (esperado na primeira vez).';
  else
    execute replace(d, 'FUNCTION public.est_cod_nome_item',
                       'FUNCTION backup.est_cod_nome_item_20261217');
    raise notice 'copia guardada em backup.est_cod_nome_item_20261217';
  end if;
end
$copia$;


-- ---------------------------------------------------------------------
--  O CÓDIGO E O NOME DO ITEM, DO JEITO DA TELA
--    É o codNomeItem em cima do prodAtualItem: o cadastro do produto
--    manda, o item só entra se o cadastro não tiver; produto juntado na
--    limpeza vale pelo que ficou; sem nome nenhum, "produto". A frase da
--    troca tem de sair IGUAL à da tela, por isso esta conta mora aqui.
-- ---------------------------------------------------------------------
create or replace function public.est_cod_nome_item(
  p_pid  text,
  p_cod  text default '',
  p_nome text default '')
returns text
language plpgsql
stable
as $$
declare p jsonb; j jsonb; jid text; q jsonb; c text; nm text;
begin
  select data into p
    from public.docs
   where colecao = 'produtos' and id = p_pid
   limit 1;

  if p is not null and coalesce(jsonb_typeof(p->'juntadoEm'),'null') <> 'null' then
    j := p->'juntadoEm';
    if jsonb_typeof(j) = 'object' then jid := j->>'id'; else jid := p->>'juntadoEm'; end if;
    if coalesce(jid,'') <> '' then
      select data into q from public.docs
       where colecao = 'produtos' and id = jid limit 1;
    end if;
    if q is null and jsonb_typeof(j) = 'object' and coalesce(j->>'cod','') <> '' then
      select data into q from public.docs
       where colecao = 'produtos'
         and data->>'cod' = j->>'cod'
         and coalesce(jsonb_typeof(data->'juntadoEm'),'null') = 'null'
       limit 1;
    end if;
    if q is not null then p := q; end if;
  end if;

  c  := coalesce(nullif(p->>'cod',''),  nullif(coalesce(p_cod,''),''),  '');
  nm := coalesce(nullif(p->>'nome',''), nullif(coalesce(p_nome,''),''), 'produto');
  return case when c <> '' then c || ' · ' else '' end || nm;
end
$$;

revoke all on function public.est_cod_nome_item(text, text, text) from public, anon;
grant execute on function public.est_cod_nome_item(text, text, text) to authenticated;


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
  ix_rec   int;
  ip       int;
  ix       int;
  ped_ser  text[];
  rec_ser  text[];
  sobra    text[];
  eh_nova  boolean[];
  troca_itens text[] := '{}'::text[];
  troca_txt   text   := '';
  troca_ok    boolean := true;
  compl    text;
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

    -- A TROCA NA CONFERÊNCIA (ajuste de 17/12): o que quem devolveu
    -- escolheu (seriesDev, gravado no pedido) contra o que o almoxarifado
    -- marcou (p_series). É a MESMA conta da contaTrocaDev da tela: lista
    -- com repetição, para a série repetida dos aparelhos antigos em duas
    -- unidades não virar troca falsa. Sem série pedida (devolução de
    -- antes da v697) não há troca a registrar.
    -- ERRO AQUI NÃO BLOQUEIA e não grava pela metade: o bloco tem a sua
    -- própria rede, e o pior que acontece é gravar sem a frase, com
    -- 'trocaNaoConferida' na resposta.
    ped_ser := '{}'::text[]; rec_ser := '{}'::text[];
    sobra   := '{}'::text[]; eh_nova := '{}'::boolean[];
    if pede_ser then
      begin
        select coalesce(array_agg(public.est_serie_norm(t.v) order by t.o), '{}'::text[])
          into ped_ser
          from jsonb_array_elements_text(coalesce(req->'seriesDev'->pid,'[]'::jsonb))
               with ordinality as t(v,o)
         where coalesce(btrim(t.v),'') <> '';

        select coalesce(array_agg(public.est_serie_norm(t.v) order by t.o), '{}'::text[])
          into rec_ser
          from jsonb_array_elements_text(coalesce(p_series->pid,'[]'::jsonb))
               with ordinality as t(v,o)
         where coalesce(btrim(t.v),'') <> '';

        if coalesce(array_length(ped_ser,1),0) > 0 then
          sobra := ped_ser;
          for ip in 1 .. coalesce(array_length(rec_ser,1),0) loop
            ix := array_position(sobra, rec_ser[ip]);
            if ix is null then
              eh_nova := eh_nova || true;
            else
              sobra   := sobra[1:ix-1] || sobra[ix+1:coalesce(array_length(sobra,1),0)];
              eh_nova := eh_nova || false;
            end if;
          end loop;
          if coalesce(array_length(sobra,1),0) > 0
             or exists(select 1 from unnest(eh_nova) z where z) then
            troca_itens := troca_itens || (
              public.est_cod_nome_item(pid, item->>'cod', item->>'nome') ||
              ': pedida '   || coalesce(nullif(array_to_string(ped_ser, ', '),''), 'nenhuma') ||
              ', recebida ' || coalesce(nullif(array_to_string(rec_ser, ', '),''), 'nenhuma'));
          end if;
        end if;
      exception when others then
        troca_ok := false;
        sobra := '{}'::text[]; eh_nova := '{}'::boolean[];
      end;
    end if;

    -- AS SÉRIES, uma por uma, ANTES do movimento. A função NÃO escolhe
    -- nenhuma: ela só confere e move as que vieram da tela.
    if p_series ? pid then
      n_ser := 0;
      ix_rec := 0;
      for serie in select * from jsonb_array_elements_text(p_series->pid) loop
        exit when n_ser >= quer;
        -- série em branco não conta (a tela faz igual): o que falta é
        -- cobrado embaixo, pela conta de quantas entraram
        continue when coalesce(btrim(serie),'') = '';
        ix_rec := ix_rec + 1;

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

        -- esta série entrou no lugar de uma que foi pedida? então a linha
        -- do histórico dela leva o complemento (o mesmo texto da tela)
        compl := '';
        if coalesce(array_length(eh_nova,1),0) >= ix_rec and eh_nova[ix_rec] then
          compl := ' — série trocada na conferência (pedida ' ||
                   coalesce(nullif(array_to_string(sobra, ', '),''), 'nenhuma') || ')';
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
                               ' — recebido por ' || quem || compl))),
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

  -- a frase da troca, do jeito da tela: itens separados por " · "
  troca_txt := coalesce(nullif(array_to_string(troca_itens, ' · '),''), '');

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
        'texto', 'Devolução recebida no almoxarifado' ||
                 case when troca_txt <> ''
                      then ' — série trocada na conferência: ' || troca_txt
                      else '' end)));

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

  -- a conta da troca não fechou: o recebimento vale, e a tela mostra um
  -- aviso discreto para o almoxarifado conferir o histórico
  return jsonb_build_object('ok', true, 'quem', quem, 'origem', origem,
    'itens', saida)
    || case when troca_ok then '{}'::jsonb
            else jsonb_build_object('trocaNaoConferida', true) end;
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
--
-- (j) A TROCA NA CONFERÊNCIA FICA ESCRITA (ajuste de 17/12). Uma
--     devolução de ensaio em que quem devolveu escolheu <SERIE_X> e o
--     almoxarifado recebeu <SERIE_Y> (as duas no estoque de quem
--     devolve), as duas do mesmo purificador:
--     begin;
--       select public.devolucao_receber('mf', '<REQ_PEDIU_X>', '2026-12-17',
--              jsonb_build_object('<PID>', jsonb_build_array('<SERIE_Y>')));
--       -- esperado: {"ok":true, ...} e SEM "trocaNaoConferida"
--       select data->'historico'->-1->>'texto' from public.docs
--        where colecao = 'requisicoes' and id = '<REQ_PEDIU_X>';
--       -- esperado, igualzinho ao da tela:
--       --   Devolução recebida no almoxarifado — série trocada na
--       --   conferência: <cód · nome>: pedida <SERIE_X>, recebida <SERIE_Y>
--       select data->'historico'->-1->>'texto' from public.docs
--        where colecao = 'series' and loja = 'mf'
--          and data->>'serieNorm' = public.est_serie_norm('<SERIE_Y>');
--       -- esperado:
--       --   Devolvido ao almoxarifado por <quem devolveu> — recebido por
--       --   <quem> — série trocada na conferência (pedida <SERIE_X>)
--       select data->'historico'->-1->>'texto' from public.docs
--        where colecao = 'series' and loja = 'mf'
--          and data->>'serieNorm' = public.est_serie_norm('<SERIE_X>');
--       -- esperado: a linha ANTIGA (a série X nem saiu do lugar)
--     rollback;
--
-- (k) SEM TROCA, NENHUMA FRASE. Duas provas:
--     · pedida = recebida
--     begin;
--       select public.devolucao_receber('mf', '<REQ_PEDIU_X>', '2026-12-17',
--              jsonb_build_object('<PID>', jsonb_build_array('<SERIE_X>')));
--       select data->'historico'->-1->>'texto' from public.docs
--        where colecao = 'requisicoes' and id = '<REQ_PEDIU_X>';
--       -- esperado: Devolução recebida no almoxarifado   (e mais nada)
--       select data->'historico'->-1->>'texto' from public.docs
--        where colecao = 'series' and loja = 'mf'
--          and data->>'serieNorm' = public.est_serie_norm('<SERIE_X>');
--       -- esperado: Devolvido ao almoxarifado por ... — recebido por ...
--       --           (sem o complemento da troca)
--     rollback;
--     · a série repetida dos aparelhos antigos, duas unidades, pedida e
--       recebida igual: NÃO é troca
--     begin;
--       select public.devolucao_receber('mf', '<REQ_2_SEMINOVOS_PEDIU_123456>',
--              '2026-12-17',
--              jsonb_build_object('<PID>', jsonb_build_array('123456','123456')));
--       select data->'historico'->-1->>'texto' from public.docs
--        where colecao = 'requisicoes' and id = '<REQ_2_SEMINOVOS_PEDIU_123456>';
--       -- esperado: Devolução recebida no almoxarifado   (e mais nada)
--     rollback;


-- =====================================================================
--  COMO VOLTAR ATRÁS
-- =====================================================================
--  A função é NOVA: desfazer é apagá-la. A tela volta sozinha a gravar
--  pelo caminho dela (a chamada passa a responder "semFuncao"), com a
--  mesma conta e a mesma escrituração — e a cobrança da série na tela
--  continua valendo.
--
--    drop function if exists public.devolucao_receber(text, text, text, jsonb);
--    drop function if exists public.est_cod_nome_item(text, text, text);
--
--  (a est_cod_nome_item também nasce aqui e só a devolucao_receber a usa;
--   apagar as duas não mexe em mais nada do banco.)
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
--
--      select pg_get_functiondef(p.oid) into d
--        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
--       where n.nspname = 'backup' and p.proname = 'est_cod_nome_item_20261217'
--       limit 1;
--      if d is not null then
--        execute replace(d, 'FUNCTION backup.est_cod_nome_item_20261217',
--                           'FUNCTION public.est_cod_nome_item');
--      end if;
--    end
--    $volta$;
