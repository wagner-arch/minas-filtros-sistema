-- ABA VENDAS · WHATSAPP SÓ PELO SISTEMA, COM CONFIRMAÇÃO DE VERDADE (30/11/2026, decisões do Wagner)
--
-- O que este arquivo faz (NADA aqui apaga dado; só acrescenta):
--   1. cópia de segurança das duas tabelas do WhatsApp (schema backup);
--   2. whatsapp_envios ganha a situação da mensagem: entregue, lida e respondida, com data e hora,
--      e o código do atendimento que o envio gerou (atend_id) e o jid que o WhatsApp devolveu;
--   3. whatsapp_conexoes ganha avisos_versao (para a função ligar os avisos de mensagem também
--      nas conexões JÁ criadas, uma vez só);
--   4. tabela nova whatsapp_numeros: número conferido, tem/não tem WhatsApp, quando, empresa (vale 30 dias);
--   5. tabela nova whatsapp_fora: anota quando o WhatsApp do sistema ficou fora do ar (sino do Administrador);
--   6. whatsapp_norm() e whatsapp_numero_no_sistema(): o cadeado — o número precisa existir em algum
--      registro da empresa (cliente/lead tel, tel2, tel3, tel4; orçamento; atendimento/atividade);
--   7. leitura: os envios e os números conferidos passam a ser lidos por QUALQUER usuário da MESMA
--      empresa (o histórico do cliente é visto por todos; antes só o próprio e o Administrador).
--      Nada de texto de mensagem fica guardado: só quem, para quem, tipo e situação.
-- Quem GRAVA continua sendo só a função "whatsapp" (chave de serviço). A exceção é whatsapp_fora,
-- em que o próprio sistema anota quando a função nem respondeu.
--
-- COMO APLICAR: inteiro, de uma vez, no SQL Editor (é tudo "if not exists" / "or replace").
-- COMO VOLTAR ATRÁS: ver o bloco no FIM do arquivo.

-- ===================== 1. cópia de segurança =====================
create schema if not exists backup;
create table if not exists backup.whatsapp_envios_20261130   as select * from public.whatsapp_envios;
create table if not exists backup.whatsapp_conexoes_20261130 as select * from public.whatsapp_conexoes;
revoke all on backup.whatsapp_envios_20261130, backup.whatsapp_conexoes_20261130 from public, anon, authenticated;

-- ===================== 2. situação da mensagem no envio =====================
alter table public.whatsapp_envios add column if not exists atend_id      text;         -- atendimento criado por este envio
alter table public.whatsapp_envios add column if not exists jid           text;         -- endereço do WhatsApp do número (pode vir sem o 9)
alter table public.whatsapp_envios add column if not exists entregue_em   timestamptz;  -- ✓✓ chegou no celular do cliente
alter table public.whatsapp_envios add column if not exists lida_em       timestamptz;  -- lida (só se o cliente não desligou a confirmação)
alter table public.whatsapp_envios add column if not exists respondida_em timestamptz;  -- o cliente mandou mensagem em até 7 dias
-- situacao continua: enviado | falhou | celular (antigos) e passa a ter também sem_whatsapp
create index if not exists whatsapp_envios_msgid on public.whatsapp_envios (mensagem_id) where mensagem_id is not null;
create index if not exists whatsapp_envios_user_tel on public.whatsapp_envios (user_id, telefone, criado_em desc);
create index if not exists whatsapp_envios_atend on public.whatsapp_envios (atend_id) where atend_id is not null;
create index if not exists whatsapp_envios_cliente on public.whatsapp_envios (loja, cliente_id, criado_em desc);

-- ===================== 3. avisos nas conexões já criadas =====================
alter table public.whatsapp_conexoes add column if not exists avisos_versao int not null default 0;

-- ===================== 4. números conferidos =====================
create table if not exists public.whatsapp_numeros (
  loja         text not null,
  numero       text not null,                -- 55 + DDD + 9 + 8 dígitos
  tem          boolean not null,             -- true: tem WhatsApp · false: não tem
  conferido_em timestamptz not null default now(),
  primary key (loja, numero)
);
alter table public.whatsapp_numeros enable row level security;

-- ===================== 5. fora do ar =====================
create table if not exists public.whatsapp_fora (
  id        bigint generated always as identity primary key,
  loja      text not null,
  user_id   uuid,
  nome      text not null default '',
  motivo    text,
  visto     boolean not null default false,  -- o Administrador já viu no sino
  criado_em timestamptz not null default now()
);
create index if not exists whatsapp_fora_loja_quando on public.whatsapp_fora (loja, criado_em desc);
alter table public.whatsapp_fora enable row level security;

-- ===================== 6. o cadeado =====================
-- normaliza para 55 + DDD + 9 + 8 dígitos (o mesmo teste da função e da tela); outra coisa → ''
create or replace function public.whatsapp_norm(t text) returns text
language plpgsql immutable as $$
declare d text := regexp_replace(coalesce(t, ''), '\D', '', 'g');
begin
  if length(d) >= 12 and left(d, 2) = '55' then d := substr(d, 3); end if;
  if length(d) = 10 and substr(d, 3, 1) ~ '[6-9]' then d := left(d, 2) || '9' || substr(d, 3); end if;
  if length(d) <> 11 or substr(d, 3, 1) <> '9' then return ''; end if;
  return '55' || d;
end $$;

-- o número existe em algum registro da empresa? (clientes e leads ficam na coleção clientes)
create or replace function public.whatsapp_numero_no_sistema(p_loja text, p_numero text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.docs d
    where d.loja = p_loja
      and d.colecao in ('clientes', 'orcamentos', 'atendimentos')
      and p_numero <> ''
      and (   public.whatsapp_norm(d.data->>'tel')  = p_numero
           or public.whatsapp_norm(d.data->>'tel2') = p_numero
           or public.whatsapp_norm(d.data->>'tel3') = p_numero
           or public.whatsapp_norm(d.data->>'tel4') = p_numero))
$$;
revoke all on function public.whatsapp_numero_no_sistema(text, text) from public, anon, authenticated;
grant execute on function public.whatsapp_numero_no_sistema(text, text) to service_role;

-- ===================== 7. quem lê =====================
drop policy if exists zapenv_le on public.whatsapp_envios;
create policy zapenv_le on public.whatsapp_envios for select to authenticated
  using (user_id = (select auth.uid()) or public.minha_empresa(loja));

drop policy if exists zapnum_le on public.whatsapp_numeros;
create policy zapnum_le on public.whatsapp_numeros for select to authenticated
  using (public.minha_empresa(loja));

drop policy if exists zapfora_le on public.whatsapp_fora;
create policy zapfora_le on public.whatsapp_fora for select to authenticated
  using ((select public.minha_funcao()) = 'Administrador' and public.minha_empresa(loja));
drop policy if exists zapfora_grava on public.whatsapp_fora;
create policy zapfora_grava on public.whatsapp_fora for insert to authenticated
  with check (user_id = (select auth.uid()) and public.minha_empresa(loja));
drop policy if exists zapfora_visto on public.whatsapp_fora;
create policy zapfora_visto on public.whatsapp_fora for update to authenticated
  using ((select public.minha_funcao()) = 'Administrador' and public.minha_empresa(loja))
  with check ((select public.minha_funcao()) = 'Administrador' and public.minha_empresa(loja));

grant select on public.whatsapp_numeros to authenticated;
grant select, insert, update on public.whatsapp_fora to authenticated;
grant all on public.whatsapp_numeros, public.whatsapp_fora to service_role;

-- ===================== CONFERÊNCIA (rodar depois de aplicar) =====================
-- select count(*) from backup.whatsapp_envios_20261130;            -- = número de envios antes
-- select public.whatsapp_norm('(37) 9 9999-0000');                  -- 5537999990000? (11 dígitos depois do 55)
-- select public.whatsapp_norm('(37) 3333-0000');                    -- '' (fixo)
-- select column_name from information_schema.columns where table_name='whatsapp_envios';

-- ===================== COMO VOLTAR ATRÁS =====================
-- (as colunas novas podem ficar: a função antiga não as usa. Para desfazer de verdade:)
-- drop policy if exists zapenv_le on public.whatsapp_envios;
-- create policy zapenv_le on public.whatsapp_envios for select to authenticated
--   using (user_id = (select auth.uid())
--          or ((select public.minha_funcao()) = 'Administrador' and public.minha_empresa(loja)));
-- drop function if exists public.whatsapp_numero_no_sistema(text, text);
-- drop function if exists public.whatsapp_norm(text);
-- drop table if exists public.whatsapp_fora;
-- drop table if exists public.whatsapp_numeros;
-- alter table public.whatsapp_conexoes drop column if exists avisos_versao;
-- alter table public.whatsapp_envios drop column if exists atend_id, drop column if exists jid,
--   drop column if exists entregue_em, drop column if exists lida_em, drop column if exists respondida_em;
-- drop index if exists whatsapp_envios_msgid, whatsapp_envios_user_tel, whatsapp_envios_atend, whatsapp_envios_cliente;
-- e republicar a função "whatsapp" anterior (git: supabase/functions/whatsapp/index.ts da v627).
-- Os dados de antes estão em backup.whatsapp_envios_20261130 e backup.whatsapp_conexoes_20261130.
