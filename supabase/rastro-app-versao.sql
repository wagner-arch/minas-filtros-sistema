-- ============================================================================
-- A VERSÃO DO APLICATIVO FICA GUARDADA NA CHAVE DO APARELHO (22/12/2026, v722)
--
-- APLICADO pelo Oráculo em 22/12/2026 — NÃO RODAR DE NOVO.
-- Migração `rastro_app_versao_v23`; a função antiga ficou copiada em
-- `backup.rastro_gravar_20261222`. Conferido por ele depois de aplicar: o
-- `anon` não executa a `rastro_aparelhos` e a `rastro_gravar` responde normal.
-- Este arquivo é o que foi aplicado: o `ultimo_ponto_em` ficou como já era
-- (`now()`), sem o `greatest(...)` que estava escrito aqui — na prática dá no
-- mesmo e o combinado era acrescentar, não mexer no que já funcionava.
--
-- O PEDIDO (Wagner, 22/12): uma lista de "quem já atualizou o aplicativo", com
-- colaborador, aparelho, versão do aplicativo, último ponto recebido e situação.
--
-- POR QUE NA CHAVE, E NÃO EM CADA PONTO: a versão é UMA por aparelho, não uma
-- por ponto. Gravá-la em `rastro_pontos` repetiria o mesmo texto em cerca de
-- 300 linhas por pessoa por dia (medido em 22/12: 15.662 linhas, 327 bytes
-- cada) sem responder nada que a chave não responda. Em `rastro_chaves` é uma
-- linha por celular, que é exatamente o que a lista mostra.
--
-- DE ONDE VEM: o aplicativo 2.3 manda o campo `app` dentro de cada ponto (ver
-- `ServicoLocalizacao.kt`). A função `rastro_gravar` já recebia o ponto inteiro
-- e IGNORAVA o que não conhecia — por isso o aplicativo novo pode entrar no ar
-- ANTES deste SQL, sem nada quebrar: a versão simplesmente ainda não é guardada.
-- O aplicativo 2.2, que não manda o campo, continua funcionando igual e aparece
-- na lista como "versão antiga" (sem versão conhecida).
--
-- SEGURANÇA: nada muda. A função continua `security definer`, continua sendo o
-- único caminho que a chave abre, o nome e a empresa continuam vindo do cadastro
-- e não do celular, os tetos (30 envios por minuto, 300 pontos por envio, 7 dias
-- de atraso) ficam exatamente como estão. O campo `app` é só TEXTO cortado em 20
-- caracteres — não decide nada no banco.
--
-- PARA VOLTAR ATRÁS: ver o fim do arquivo.
-- ============================================================================

-- ------------------------------------------------- 1) as duas colunas novas
-- Nada é removido nem renomeado: só se acrescenta.
alter table public.rastro_chaves add column if not exists app_versao text;
alter table public.rastro_chaves add column if not exists app_versao_em timestamptz;

comment on column public.rastro_chaves.app_versao is
  'Versão do aplicativo que este aparelho estava usando no último ponto enviado (ex.: 2.3). Vem do campo "app" do ponto, a partir da versão 2.3.';
comment on column public.rastro_chaves.app_versao_em is
  'Quando a versão acima mudou pela última vez.';

-- ---------------------------------------- 2) a gravação passa a anotar a versão
-- É a MESMA função de antes, com um único acréscimo, marcado com (2.3) abaixo.
create or replace function public.rastro_gravar(p_chave text, p_pontos jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions', 'pg_temp'
as $$
declare
  TETO_MINUTO constant integer := 30;    -- envios por aparelho por minuto
  TETO_PONTOS constant integer := 300;   -- pontos por envio
  DIAS_PARADO constant integer := 30;    -- aparelho sem mandar nada: a chave morre
  DIAS_ATRAS  constant integer := 7;     -- ponto mais velho que isto não entra
  v_hash text;
  v_c public.rastro_chaves%rowtype;
  v_nome text; v_loja text; v_ativo boolean;
  v_p jsonb;
  v_em timestamptz; v_lat double precision; v_lng double precision;
  v_motivo text;
  v_gravados integer := 0;
  v_recusados integer := 0;
  v_app text;                            -- (2.3) a versão que o aplicativo disse ter
begin
  if coalesce(p_chave, '') = '' then return jsonb_build_object('ok', false, 'erro', 'sem chave'); end if;
  v_hash := encode(digest(p_chave, 'sha256'), 'hex');

  select * into v_c from public.rastro_chaves where chave_hash = v_hash limit 1;
  if v_c.id is null then return jsonb_build_object('ok', false, 'erro', 'chave desconhecida'); end if;
  if v_c.revogada_em is not null then return jsonb_build_object('ok', false, 'erro', 'chave revogada'); end if;

  /* 30 dias sem mandar nada: a chave morre sozinha */
  if coalesce(v_c.ultimo_ponto_em, v_c.criada_em) < now() - (DIAS_PARADO || ' days')::interval then
    update public.rastro_chaves set revogada_em = now(), revogada_por = 'sistema',
           motivo = 'aparelho passou ' || DIAS_PARADO || ' dias sem mandar localização'
     where id = v_c.id;
    return jsonb_build_object('ok', false, 'erro', 'chave vencida');
  end if;

  /* o nome e a empresa vêm do CADASTRO, nunca do celular */
  select p.nome, p.loja, p.ativo into v_nome, v_loja, v_ativo
    from public.perfis p where p.user_id = v_c.user_id limit 1;
  if v_nome is null or v_ativo is not true then
    update public.rastro_chaves set revogada_em = now(), revogada_por = 'sistema',
           motivo = 'colaborador desativado no cadastro'
     where id = v_c.id;
    return jsonb_build_object('ok', false, 'erro', 'cadastro inativo');
  end if;

  /* teto de envios por minuto: um celular com defeito não enche o banco */
  if v_c.janela_em is null or v_c.janela_em < now() - interval '1 minute' then
    update public.rastro_chaves set janela_em = now(), janela_envios = 1 where id = v_c.id;
  elsif v_c.janela_envios >= TETO_MINUTO then
    return jsonb_build_object('ok', false, 'erro', 'muitos envios por minuto');
  else
    update public.rastro_chaves set janela_envios = janela_envios + 1 where id = v_c.id;
  end if;

  if p_pontos is null or jsonb_typeof(p_pontos) <> 'array' then
    return jsonb_build_object('ok', true, 'gravados', 0, 'recusados', 0);
  end if;
  if jsonb_array_length(p_pontos) > TETO_PONTOS then
    return jsonb_build_object('ok', false, 'erro', 'pontos demais num envio só');
  end if;

  for v_p in select * from jsonb_array_elements(p_pontos) loop
    v_motivo := null;
    begin v_em := (v_p->>'em')::timestamptz; exception when others then v_em := null; end;
    begin v_lat := (v_p->>'lat')::double precision; exception when others then v_lat := null; end;
    begin v_lng := (v_p->>'lng')::double precision; exception when others then v_lng := null; end;

    /* (2.3) A VERSÃO DO APLICATIVO: texto curto, só para a lista da gestão. Fica a do
       último ponto do envio que trouxer alguma; ponto sem o campo não apaga a de antes
       (é o aplicativo 2.2, que não manda nada). Cortada em 20 caracteres de propósito:
       o que vem do celular nunca entra aqui do tamanho que quiser. */
    if nullif(trim(coalesce(v_p->>'app', '')), '') is not null then
      v_app := left(trim(v_p->>'app'), 20);
    end if;

    if v_em is null then v_motivo := 'sem a hora do ponto';
    elsif v_lat is null or v_lng is null then v_motivo := 'sem a localização';
    elsif v_em > now() + interval '5 minutes' then v_motivo := 'hora no futuro';
    elsif v_em < now() - (DIAS_ATRAS || ' days')::interval then v_motivo := 'ponto com mais de ' || DIAS_ATRAS || ' dias';
    end if;

    if v_motivo is not null then
      insert into public.rastro_recusados (chave_id, user_id, aparelho, vendedor, loja, em, lat, lng, motivo)
      values (v_c.id, v_c.user_id, v_c.aparelho, v_nome, v_loja, v_em, v_lat, v_lng, v_motivo);
      v_recusados := v_recusados + 1;
    else
      /* reenvio não duplica: o mesmo ponto (pessoa e hora) entra uma vez só */
      insert into public.rastro_pontos (user_id, vendedor, loja, em, lat, lng, precisao, velocidade, bateria, parado)
      select v_c.user_id, v_nome, v_loja, v_em, v_lat, v_lng,
             nullif(v_p->>'precisao','')::real, nullif(v_p->>'velocidade','')::real,
             nullif(v_p->>'bateria','')::smallint, coalesce((v_p->>'parado')::boolean, false)
       where not exists (select 1 from public.rastro_pontos r
                          where r.user_id = v_c.user_id and r.em = v_em);
      if found then v_gravados := v_gravados + 1; end if;
    end if;
  end loop;

  update public.rastro_chaves
     set ultimo_ponto_em = now(),
         pontos_gravados = pontos_gravados + v_gravados,
         /* (2.3) só mexe quando veio versão e ela é diferente da que já estava */
         app_versao    = case when v_app is not null then v_app else app_versao end,
         app_versao_em = case when v_app is not null and v_app is distinct from app_versao
                              then now() else app_versao_em end
   where id = v_c.id;

  return jsonb_build_object('ok', true, 'gravados', v_gravados, 'recusados', v_recusados);
end;
$$;

-- -------------------------------------- 3) a lista que a tela da gestão lê
-- A `rastro_chaves_ativas()` de antes CONTINUA EXISTINDO e sem mudança nenhuma:
-- quem já a chamava não sente nada. Esta aqui é outra função, com o que a lista
-- "Quem já atualizou o aplicativo" precisa a mais — a versão e desde quando.
-- A empresa aberta é filtrada na tela, pelo campo `loja`, como no resto do sistema.
create or replace function public.rastro_aparelhos()
returns table (id uuid, colaborador text, aparelho text, modelo text, loja text,
               criada_em timestamptz, ultimo_ponto_em timestamptz, pontos_gravados bigint,
               app_versao text, app_versao_em timestamptz)
language sql
security definer
set search_path to 'public', 'pg_temp'
as $$
  select c.id, p.nome, c.aparelho, c.modelo, p.loja, c.criada_em, c.ultimo_ponto_em,
         c.pontos_gravados, c.app_versao, c.app_versao_em
    from public.rastro_chaves c
    left join public.perfis p on p.user_id = c.user_id
   where c.revogada_em is null
     and (c.user_id = auth.uid() or sou_gestao_rastreio())
   order by p.nome, c.criada_em desc;
$$;

revoke all on function public.rastro_aparelhos() from public;
grant execute on function public.rastro_aparelhos() to authenticated;

-- ============================================================================
-- PARA VOLTAR ATRÁS
--   1) a lista nova deixa de existir (a antiga nunca foi tocada):
--        drop function if exists public.rastro_aparelhos();
--   2) a gravação volta a ser a de antes: rode de novo o trecho
--      "GRAVAR A LOCALIZAÇÃO" do arquivo supabase/rastro-chave.sql.
--   3) as duas colunas podem ficar onde estão, vazias; nada as lê.
-- Nenhum ponto, nenhuma parada e nenhuma chave são alterados por este arquivo.
-- ============================================================================
