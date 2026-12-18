-- =====================================================================
-- LINKS DO PRESTADOR DE SERVIÇO  (Sistema Minas Filtros, 17/12/2026, v706)
--
-- Para que serve (regra do Wagner, 17/12):
--   1. SERVIÇO: a venda com "Prestador de serviço para executar? Sim" manda ao
--      prestador, pelo WhatsApp, o cliente, o endereço, os produtos, o serviço,
--      o valor, o dia e o horário, com um LINK. Depois do serviço o prestador
--      abre o link, colhe a assinatura do cliente (a foto é opcional) e conclui.
--      O sistema traz isso para o pedido: a instalação fecha e o valor da tabela
--      dele entra em "a receber".
--   2. RECIBO: o pagamento ao prestador (Pix ou dinheiro, sempre com o
--      comprovante) pode ir por um LINK: o prestador vê o recibo e o comprovante
--      e assina o recebimento de longe.
--
-- Como rodar: painel do Supabase > SQL Editor > cole este arquivo > Run.
-- Pode rodar quantas vezes quiser (tudo é "if not exists" / "or replace").
-- NADA é alterado nas tabelas que já existem: só nasce a tabela nova
-- prestador_links e as duas funções públicas dela.
--
-- Segurança, em uma linha: o prestador NÃO entra no banco. Ele só chama duas
-- funções (security definer) que leem e gravam UMA linha, a do token do link.
-- Quem tem login só enxerga os links da própria empresa (minha_empresa).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tabela: um link por serviço enviado ou por recibo a assinar
-- ---------------------------------------------------------------------
create table if not exists public.prestador_links (
  token          uuid        primary key default gen_random_uuid(),
  loja           text        not null,
  tipo           text        not null,              -- 'servico' | 'recibo'
  ref_id         text        not null,              -- id do pedido (servico) ou do recibo (recibo)
  ref_numero     text,
  prestador_id   text,
  prestador      text,
  dados          jsonb       not null,              -- o que o prestador vê (montado pelo sistema)
  criado_por     text,
  criado_em      timestamptz not null default now(),
  expira_em      timestamptz not null,
  status         text        not null default 'pendente',
  assinatura     text,                              -- imagem (dataURL)
  assinante_nome text,
  foto           text,                              -- foto do serviço (opcional, dataURL)
  obs            text,                              -- o que o prestador escreveu do serviço
  concluido_em   timestamptz,
  navegador      text,
  aplicado_em    timestamptz,                       -- quando o sistema trouxe para o pedido/recibo
  constraint prestador_links_tipo_ok   check (tipo in ('servico','recibo')),
  constraint prestador_links_status_ok check (status in ('pendente','concluido','cancelado')),
  constraint prestador_links_dados_tam check (pg_column_size(dados) <= 9000000),
  constraint prestador_links_assin_tam check (assinatura is null or length(assinatura) <= 2000000),
  constraint prestador_links_foto_tam  check (foto is null or length(foto) <= 4000000),
  constraint prestador_links_obs_tam   check (obs is null or length(obs) <= 4000)
);

create index if not exists prestador_links_ref_idx
  on public.prestador_links (ref_id);
create index if not exists prestador_links_novos_idx
  on public.prestador_links (loja, status, aplicado_em);

comment on table public.prestador_links is
  'Links do prestador de serviço: o serviço a executar (assinatura do cliente) e o recibo a assinar. Regra do Wagner, 17/12/2026.';

-- ---------------------------------------------------------------------
-- 2. RLS: quem tem login cuida dos links DA SUA EMPRESA; sem login, nada
-- ---------------------------------------------------------------------
alter table public.prestador_links enable row level security;

drop policy if exists prestador_links_select on public.prestador_links;
create policy prestador_links_select on public.prestador_links
  for select to authenticated
  using ((select public.meu_nome()) is not null and public.minha_empresa(loja));

drop policy if exists prestador_links_insert on public.prestador_links;
create policy prestador_links_insert on public.prestador_links
  for insert to authenticated
  with check ((select public.meu_nome()) is not null and public.minha_empresa(loja));

drop policy if exists prestador_links_update on public.prestador_links;
create policy prestador_links_update on public.prestador_links
  for update to authenticated
  using ((select public.meu_nome()) is not null and public.minha_empresa(loja))
  with check ((select public.meu_nome()) is not null and public.minha_empresa(loja));

revoke all on public.prestador_links from anon, public;
grant select, insert, update on public.prestador_links to authenticated;
grant all on public.prestador_links to service_role;

-- ---------------------------------------------------------------------
-- 3. O que o PRESTADOR pode fazer: duas funções, só com o token do link
-- ---------------------------------------------------------------------

-- 3.1 abrir o link
create or replace function public.prestador_link_abrir(p_token uuid)
returns json
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v record;
begin
  if p_token is null then
    return json_build_object('ok', false, 'motivo', 'link_invalido');
  end if;
  select * into v from public.prestador_links where token = p_token;
  if not found then
    return json_build_object('ok', false, 'motivo', 'link_invalido');
  end if;
  if v.status = 'cancelado' then
    return json_build_object('ok', false, 'motivo', 'cancelado');
  end if;
  if v.status = 'pendente' and v.expira_em < now() then
    return json_build_object('ok', false, 'motivo', 'expirado', 'expira_em', v.expira_em);
  end if;
  return json_build_object(
    'ok',           true,
    'tipo',         v.tipo,
    'numero',       v.ref_numero,
    'prestador',    v.prestador,
    'dados',        v.dados,
    'status',       v.status,
    'expira_em',    v.expira_em,
    'concluido_em', v.concluido_em,
    'assinante',    v.assinante_nome
  );
end;
$fn$;

-- 3.2 concluir (uma vez só; depois o link só mostra o que foi feito)
--     serviço: assinatura do cliente obrigatória, foto opcional, observação obrigatória
--     recibo:  assinatura do prestador obrigatória
create or replace function public.prestador_link_concluir(
  p_token      uuid,
  p_assinatura text,
  p_nome       text default null,
  p_foto       text default null,
  p_obs        text default null,
  p_navegador  text default null
)
returns json
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v record;
  v_quando timestamptz := now();
begin
  if p_token is null then
    return json_build_object('ok', false, 'motivo', 'link_invalido');
  end if;
  select * into v from public.prestador_links where token = p_token for update;
  if not found then
    return json_build_object('ok', false, 'motivo', 'link_invalido');
  end if;
  if v.status = 'concluido' then
    return json_build_object('ok', false, 'motivo', 'ja_concluido', 'concluido_em', v.concluido_em);
  end if;
  if v.status = 'cancelado' then
    return json_build_object('ok', false, 'motivo', 'cancelado');
  end if;
  if v.expira_em < now() then
    return json_build_object('ok', false, 'motivo', 'expirado');
  end if;
  if p_assinatura is null or p_assinatura !~ '^data:image/(png|jpeg);base64,' then
    return json_build_object('ok', false, 'motivo', 'assinatura_invalida');
  end if;
  if length(p_assinatura) > 2000000 then
    return json_build_object('ok', false, 'motivo', 'assinatura_grande');
  end if;
  if length(btrim(coalesce(p_nome,''))) < 3 then
    return json_build_object('ok', false, 'motivo', 'falta_nome');
  end if;
  if v.tipo = 'servico' then
    if length(btrim(coalesce(p_obs,''))) < 3 then
      return json_build_object('ok', false, 'motivo', 'falta_obs');
    end if;
    if p_foto is not null and p_foto <> '' then
      if p_foto !~ '^data:image/(png|jpeg|webp);base64,' then
        return json_build_object('ok', false, 'motivo', 'foto_invalida');
      end if;
      if length(p_foto) > 4000000 then
        return json_build_object('ok', false, 'motivo', 'foto_grande');
      end if;
    end if;
  end if;

  update public.prestador_links
     set status         = 'concluido',
         assinatura     = p_assinatura,
         assinante_nome = left(btrim(p_nome), 120),
         foto           = case when v.tipo = 'servico' then nullif(p_foto,'') else null end,
         obs            = case when v.tipo = 'servico' then left(btrim(coalesce(p_obs,'')), 4000) else null end,
         navegador      = left(coalesce(p_navegador,''), 300),
         concluido_em   = v_quando
   where token = p_token;

  return json_build_object('ok', true, 'concluido_em', v_quando, 'tipo', v.tipo);
end;
$fn$;

-- As duas funções são o ÚNICO caminho de quem não tem login.
revoke all on function public.prestador_link_abrir(uuid) from public;
revoke all on function public.prestador_link_concluir(uuid, text, text, text, text, text) from public;
grant execute on function public.prestador_link_abrir(uuid)                               to anon, authenticated;
grant execute on function public.prestador_link_concluir(uuid, text, text, text, text, text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 4. Conferência rápida (opcional)
-- ---------------------------------------------------------------------
-- select token, loja, tipo, ref_numero, prestador, status, criado_em, concluido_em, aplicado_em
--   from public.prestador_links order by criado_em desc limit 20;

-- ---------------------------------------------------------------------
-- 5. Voltar atrás (só se precisar): apaga a tabela nova e as duas funções.
--    Nada mais do sistema depende delas; os pedidos e recibos ficam como estão.
-- ---------------------------------------------------------------------
-- drop function if exists public.prestador_link_concluir(uuid, text, text, text, text, text);
-- drop function if exists public.prestador_link_abrir(uuid);
-- drop table if exists public.prestador_links;
