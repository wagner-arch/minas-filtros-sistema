-- ABA VENDAS — "Pedir o WhatsApp conectado" (30/11/2026)
-- NÃO APLICADO. Espera a conferência do Oráculo e o sim do Wagner (regra de convivência 3).
--
-- PARA QUE SERVE
--   Guarda cada período em que a conexão de WhatsApp de uma pessoa ficou fora (desconectada ou
--   esperando o QR Code): início e fim. A lista de conexões do Administrador soma, para quem está
--   marcado "Pedir o WhatsApp conectado", quanto tempo ficou desconectado HOJE só ENTRE AS BATIDAS DE
--   PONTO do dia: da batida de entrada à de saída, sem o intervalo do almoço (da saída para o almoço à
--   volta). Sem batida de entrada no dia, nada conta; "bate ponto: não" na ficha, não calcula. A conta é
--   feita na função (só lê o ponto, nunca grava nele); esta tabela guarda só início e fim de cada queda.
--
-- QUEM GRAVA
--   Só a função "whatsapp" (service_role), quando a situação muda: sincronizar (a cada consulta e na
--   faxina de 5 em 5 minutos), desconectar, desligar pelo Administrador e faxina de inativo/bloqueado.
--   Ninguém grava pela tela. Período aberto = fim nulo; no máximo um aberto por pessoa.
--
-- O QUE NÃO MUDA
--   Nenhuma tabela existente é alterada. Nenhum dado de cliente entra aqui (só user_id, empresa e horários).

-- 1) cópia de segurança antes de qualquer mudança (a tabela de conexões é a que a função lê junto)
create schema if not exists backup;
create table if not exists backup.whatsapp_conexoes_20261130b as select * from public.whatsapp_conexoes;
revoke all on backup.whatsapp_conexoes_20261130b from public, anon, authenticated;

-- 2) a tabela dos períodos desconectados
create table if not exists public.whatsapp_desconexoes (
  id        bigint generated always as identity primary key,
  user_id   uuid not null,
  loja      text not null,
  inicio    timestamptz not null default now(),
  fim       timestamptz,
  motivo    text
);
-- no máximo UM período aberto por pessoa (duas consultas ao mesmo tempo não abrem dois)
create unique index if not exists whatsapp_desconexoes_um_aberto on public.whatsapp_desconexoes (user_id) where fim is null;
create index if not exists whatsapp_desconexoes_user_quando on public.whatsapp_desconexoes (user_id, inicio desc);
create index if not exists whatsapp_desconexoes_loja_quando on public.whatsapp_desconexoes (loja, inicio desc);

-- 3) segurança: ligada; sem login não vê nada; só o Administrador da mesma empresa lê; ninguém grava pela tela
alter table public.whatsapp_desconexoes enable row level security;
revoke all on public.whatsapp_desconexoes from public, anon, authenticated;
grant select on public.whatsapp_desconexoes to authenticated;
grant all on public.whatsapp_desconexoes to service_role;
drop policy if exists zapdesc_le on public.whatsapp_desconexoes;
create policy zapdesc_le on public.whatsapp_desconexoes for select to authenticated
  using ((select public.minha_funcao()) = 'Administrador' and public.minha_empresa(loja));
-- (sem política de insert/update/delete para authenticated: só a função grava)

-- COMO VOLTAR ATRÁS
--   A tabela é nova e nada depende dela fora da função "whatsapp". Para desfazer:
--     1) publicar de volta a função anterior (v4), que não lê nem grava esta tabela;
--     2) drop table if exists public.whatsapp_desconexoes;
--   A cópia backup.whatsapp_conexoes_20261130b fica guardada (não é usada para voltar; é só segurança).
