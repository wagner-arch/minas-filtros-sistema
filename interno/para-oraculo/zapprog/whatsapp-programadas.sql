-- MENSAGEM PROGRAMADA COM ENVIO AUTOMÁTICO (28/12/2026, plano aprovado pelo Wagner)
--
-- O QUE FAZ
--   A mensagem programada (follow-up) continua sendo uma ATIVIDADE (coleção "atendimentos" do docs),
--   mas a SITUAÇÃO dela passa a morar aqui, numa tabela que só o servidor muda, com trava por linha:
--     programada → enviando → enviada · tentando (de novo) · precisa (de você) · cancelada · excluida.
--   Motivo: o sistema grava o documento inteiro de uma vez, sem conferir quem gravou por último; uma tela
--   aberta com dados velhos poderia apagar o "enviando" e a mensagem sairia duas vezes. Aqui não: toda
--   mudança é um UPDATE condicional (código + versão + situação permitida) — só uma chamada consegue.
--   A atividade guarda uma CÓPIA da situação (zapPrgSit) e o histórico, só para a tela mostrar; quem
--   escreve essa cópia é o servidor (whatsapp_prog_espelho), mesclando campos, nunca o documento inteiro.
--
-- QUEM GRAVA: só a função "whatsapp" (chave de serviço). Os usuários só LEEM as da própria empresa.
-- O ROBÔ: de minuto em minuto o banco confere se há mensagem vencida, nova tentativa ou aviso a dar e,
--   SÓ quando há, chama a função "whatsapp" (acao "programadas_rodar", com o segredo do cofre — o mesmo
--   da faxina). A conferência é barata: um índice pela situação.
--
-- NENHUMA CHAVE NESTE ARQUIVO. Nada é apagado: excluir é situação "excluida" (fica quem, quando e o texto).
--
-- APLICAR: este arquivo inteiro, uma vez (pode rodar de novo sem estrago). Depois, a tarefa agendada no fim.
-- VOLTAR ATRÁS (para o robô; as mensagens continuam com 1 clique no sino):
--   select cron.unschedule('whatsapp-programadas');

-- ---------- 1. a situação de cada mensagem ----------
create table if not exists public.whatsapp_programadas (
  id                 text primary key,               -- o código da atividade (docs atendimentos)
  loja               text not null check (loja in ('mf','wf')),
  cliente_id         text,
  cliente_nome       text,
  telefone           text,
  texto              text not null,
  quando             timestamptz not null,            -- o dia e a hora marcados
  envia_em           timestamptz not null,            -- quando pode sair (7h–21h, sem domingo e feriado)
  aviso_em           timestamptz,                     -- quando avisar, se o WhatsApp estiver desconectado
  aviso_dado_em      timestamptz,                     -- um aviso por mensagem
  aviso_resultado    text,
  automatico         boolean not null default true,
  situacao           text not null default 'programada'
                     check (situacao in ('programada','enviando','enviada','tentando','precisa','cancelada','excluida')),
  remetente          text not null,                   -- o nome de quem envia
  programou          text not null,                   -- o nome de quem programou
  programada_em      timestamptz not null default now(),  -- marco do "o cliente mandou mensagem depois"
  tentativas         int not null default 0,
  primeira_falha_em  timestamptz,
  proxima_em         timestamptz,
  motivo             text,
  para_adm           boolean not null default false,  -- "precisa" que vai também ao Administrador (pessoa saiu)
  enviando_desde     timestamptz,
  enviando_por       text,                            -- 'robo' ou o nome de quem clicou
  situacao_antes     text,                            -- para devolver se o "enviar agora" não sair
  envio_id           text,                            -- whatsapp_envios.id
  enviada_em         timestamptz,
  enviada_por        text,                            -- o nome dono do WhatsApp que enviou
  enviada_auto       boolean,
  versao             int not null default 1,          -- muda a cada mudança (trava otimista)
  historico          jsonb not null default '[]'::jsonb,
  excluida_por       text,
  excluida_em        timestamptz,
  criado_em          timestamptz not null default now(),
  atualizado_em      timestamptz not null default now()
);
create index if not exists whatsapp_prog_fila on public.whatsapp_programadas (situacao, envia_em)
  where situacao in ('programada','tentando','enviando');
create index if not exists whatsapp_prog_loja on public.whatsapp_programadas (loja, situacao);
alter table public.whatsapp_programadas enable row level security;

drop policy if exists zapprog_le on public.whatsapp_programadas;
create policy zapprog_le on public.whatsapp_programadas for select to authenticated
  using (public.minha_empresa(loja));

-- ---------- 2. a hora da ÚLTIMA mensagem recebida de cada número (sem texto, sem conteúdo) ----------
-- Por conexão (a pessoa que recebeu). Serve só à regra "o cliente mandou mensagem depois que ela foi
-- programada". Ninguém lê pela tela.
create table if not exists public.whatsapp_recebidas (
  user_id    uuid not null,
  numero     text not null,
  ultima_em  timestamptz not null,
  primary key (user_id, numero)
);
alter table public.whatsapp_recebidas enable row level security;

-- neste banco tabela nova não ganha permissão sozinha
grant all on public.whatsapp_programadas, public.whatsapp_recebidas to service_role;
grant select on public.whatsapp_programadas to authenticated;

-- ---------- 3. a cópia da situação na atividade (só o servidor) ----------
-- Mescla p_campos no documento e acrescenta p_hist ao histórico. Nunca troca o documento inteiro.
create or replace function public.whatsapp_prog_espelho(p_loja text, p_id text, p_campos jsonb, p_hist jsonb)
returns boolean
language plpgsql security definer set search_path = public as $fn$
declare n int;
begin
  update public.docs d
     set data = (d.data || coalesce(p_campos, '{}'::jsonb))
                || jsonb_build_object('historico',
                     (case when jsonb_typeof(d.data->'historico') = 'array' then d.data->'historico' else '[]'::jsonb end)
                     || (case when jsonb_typeof(p_hist) = 'array' then p_hist else '[]'::jsonb end)),
         atualizado_em = now()
   where d.colecao = 'atendimentos' and d.id = p_id and d.loja = p_loja;
  get diagnostics n = row_count;
  return n > 0;
end $fn$;
revoke all on function public.whatsapp_prog_espelho(text, text, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.whatsapp_prog_espelho(text, text, jsonb, jsonb) to service_role;

-- ---------- 4. o robô: chama a função só quando há o que fazer ----------
create or replace function public.disparar_mensagens_programadas() returns void
language plpgsql security definer set search_path = public, vault as $fn$
declare v_seg text;
begin
  if not exists (
    select 1 from public.whatsapp_programadas p
     where (p.situacao = 'programada' and p.automatico and p.envia_em <= now())
        or (p.situacao = 'tentando' and p.proxima_em <= now())
        or (p.situacao in ('programada','tentando') and p.automatico and p.aviso_dado_em is null and p.aviso_em <= now())
        or (p.situacao = 'enviando' and p.enviando_desde < now() - interval '10 minutes')
  ) then return; end if;
  select decrypted_secret into v_seg from vault.decrypted_secrets where name = 'whatsapp_segredo';
  if v_seg is null then return; end if;
  perform net.http_post(
    url := 'https://clnccthtvfuetmfwuanu.supabase.co/functions/v1/whatsapp',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-segredo', v_seg),
    body := jsonb_build_object('acao', 'programadas_rodar'),
    timeout_milliseconds := 120000);
end $fn$;
revoke all on function public.disparar_mensagens_programadas() from public, anon, authenticated;

-- ---------- 5. a tarefa agendada (rodar à parte, depois de publicar a função "whatsapp" nova) ----------
--   select cron.schedule('whatsapp-programadas', '* * * * *', 'select public.disparar_mensagens_programadas()');
-- conferir:  select jobid, jobname, schedule, active from cron.job where jobname = 'whatsapp-programadas';
-- desligar:  select cron.unschedule('whatsapp-programadas');
