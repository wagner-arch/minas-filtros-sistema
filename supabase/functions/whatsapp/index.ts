// Edge Function "whatsapp" — Sistema Minas Filtros (06/11/2026; 30/11/2026: só pelo sistema, com confirmação)
//
// PARA QUE SERVE
//   É a ÚNICA peça que fala com o WhatsApp. Hoje o provedor é a Evolution API da Minas Filtros
//   (VPS, /opt/minasfiltros); para trocar pelo caminho oficial da Meta no futuro, troca-se só o
//   objeto PROVEDOR abaixo — as telas e os botões do sistema continuam iguais.
//
// QUEM CHAMA
//   - o sistema, com a sessão de quem está logado (Authorization: Bearer <token>);
//   - o banco, de 5 em 5 minutos (acao "faxina", cabeçalho x-segredo);
//   - a Evolution, com os avisos (?s=<segredo>): conexão caiu/voltou, situação da mensagem
//     (entregue/lida) e mensagem recebida (só para saber SE o cliente respondeu).
//   Por isso "Verify JWT" fica DESLIGADO: a função confere o token por conta própria.
//
// REGRAS (06/11; trocadas em 30/11 pelas decisões dele)
//   - TODO usuário ativo conecta. Desde 01/12 (v635) o "Bloquear o WhatsApp do sistema" saiu da ficha e a
//     função IGNORA o zapBloqueado (o campo e o histórico continuam guardados na ficha); só o INATIVO não usa.
//     A marca antiga zapConectar não vale mais (campo fica guardado).
//   - ação "conferir_numero" (01/12): a tela pergunta, antes do envio MANUAL, se o telefone serve e se está
//     em algum cadastro da empresa — só para a empresa permitida da pessoa; só lê, não grava nada.
//   - uma conexão por pessoa. Quem é "ambas" usa a MESMA conexão nas duas empresas; cada envio,
//     conferência e contagem fica na empresa ABERTA no envio. Os outros ficam presos à empresa em que conectaram.
//   - envia só para número que EXISTE em algum registro da empresa (cliente/lead tel..tel4, orçamento,
//     atendimento/atividade) — saiu a regra dos 30 dias; só celular com DDD; número conferido no
//     WhatsApp (resultado guardado 30 dias em whatsapp_numeros); 20 s entre envios e 60 por hora
//     por conexão (somando as duas empresas: o chip é um só); um cliente por chamada.
//   - situação da mensagem em whatsapp_envios: enviada → entregue → lida; e respondida, quando chega
//     mensagem do número em até 7 dias (só a mais NOVA ainda sem resposta; nada do texto é guardado;
//     número sem envio recente é ignorado). O sistema nunca marca nada como lido no celular.
//   - Evolution fora do ar: avisa com a frase combinada e anota em whatsapp_fora (sino do Administrador).
//
// SEGREDOS (nenhum no repositório): endereço, chave da Evolution e o segredo ficam no cofre do banco,
//   lidos por public.whatsapp_config() (só o servidor executa).

import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const SUPA_URL = Deno.env.get("SUPABASE_URL")!;
const SUPA_SR = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const sb = createClient(SUPA_URL, SUPA_SR, { auth: { persistSession: false } });

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const TIPOS = ["pedido_pdf", "link_assinatura", "manutencao", "conversa", "aniversario", "cobranca", "atividade",
  "orcamento_pdf", "os_pdf", "followup"];
const INTERVALO_S = 20, POR_HORA = 60, DIAS_NUMERO = 30, DIAS_RESPOSTA = 7;
const AVISOS_VERSAO = 2;   // 1 = só conexão (06/11) · 2 = conexão + situação da mensagem + mensagem recebida (30/11)
const EVENTOS = ["CONNECTION_UPDATE", "MESSAGES_UPDATE", "MESSAGES_UPSERT"];
const FORA_DO_AR = "O WhatsApp do sistema está fora do ar no momento. Tente de novo em alguns minutos.";
const DDDS = new Set(("11 12 13 14 15 16 17 18 19 21 22 24 27 28 31 32 33 34 35 37 38 41 42 43 44 45 46 47 48 49 51 53 54 55 " +
  "61 62 63 64 65 66 67 68 69 71 73 74 75 77 79 81 82 83 84 85 86 87 88 89 91 92 93 94 95 96 97 98 99").split(" "));

function resp(o: unknown, status = 200) {
  return new Response(JSON.stringify(o), { status, headers: { ...CORS, "Content-Type": "application/json" } });
}
/* recusa com dados para a tela (espera, limite, semWhatsapp, semDDD, conectar…) */
class Recusa extends Error {
  extra: Record<string, unknown>;
  constructor(m: string, extra: Record<string, unknown> = {}) { super(m); this.extra = extra; }
}
class ForaDoAr extends Error {}

/* só os dígitos, sem o 55 do país */
function digitosBR(t: string) {
  let d = String(t || "").replace(/\D/g, "");
  if (d.length >= 12 && d.startsWith("55")) d = d.slice(2);
  return d;
}
/* celular brasileiro com DDD: 55 + DDD + 9 + 8 dígitos (o mesmo teste do sistema e do banco) */
export function celularBR(t: string): string | null {
  let d = digitosBR(t);
  if (d.length === 10 && /^[6-9]/.test(d.slice(2))) d = d.slice(0, 2) + "9" + d.slice(2);   /* celular antigo sem o 9 */
  if (d.length !== 11) return null;
  if (!DDDS.has(d.slice(0, 2)) || d[2] !== "9") return null;
  return "55" + d;
}
/* por que o telefone não serve: semDDD | fixo | invalido */
export function defeitoTelefone(t: string): string | null {
  const d = digitosBR(t);
  if (d.length < 10) return "semDDD";
  if (celularBR(t)) return null;
  if (d.length === 10 && /^[2-5]/.test(d.slice(2))) return "fixo";
  return "invalido";
}

let CFG: { url: string; chave: string; segredo: string | null } | null = null;
async function cfg() {
  if (CFG) return CFG;
  const { data, error } = await sb.rpc("whatsapp_config");
  if (error || !data || !data.url || !data.chave) throw new Error("WhatsApp do sistema sem configuração no cofre.");
  CFG = { url: String(data.url).replace(/\/$/, ""), chave: data.chave, segredo: data.segredo || null };
  return CFG;
}

/* ===================== PROVEDOR (hoje: Evolution API v2) ===================== */
async function evo(metodo: string, caminho: string, corpo?: unknown) {
  const c = await cfg();
  let r: Response;
  try {
    r = await fetch(c.url + caminho, {
      method: metodo,
      headers: { "Content-Type": "application/json", apikey: c.chave },
      body: corpo === undefined ? undefined : JSON.stringify(corpo),
      signal: AbortSignal.timeout(25000),
    });
  } catch (e) {
    throw new ForaDoAr("Evolution não respondeu: " + String((e as Error).message || e));   /* VPS fora, tempo esgotado */
  }
  if (r.status >= 500) throw new ForaDoAr("Evolution respondeu " + r.status);
  const txt = await r.text();
  let dados: any = {};
  try { dados = txt ? JSON.parse(txt) : {}; } catch { dados = { texto: txt }; }
  return { ok: r.ok, status: r.status, dados };
}
async function urlDosAvisos() {
  const c = await cfg();
  return c.segredo ? SUPA_URL + "/functions/v1/whatsapp?s=" + c.segredo : null;
}
const PROVEDOR = {
  async existe(inst: string) {
    const r = await evo("GET", "/instance/fetchInstances?instanceName=" + encodeURIComponent(inst));
    const x = Array.isArray(r.dados) ? r.dados[0] : null;
    return x || null;
  },
  async estado(inst: string): Promise<{ situacao: string; numero: string | null }> {
    const x = await PROVEDOR.existe(inst);
    if (!x) return { situacao: "desconectado", numero: null };
    const st = String(x.connectionStatus || x.instance?.state || "").toLowerCase();
    const num = String(x.ownerJid || x.owner || "").split("@")[0].replace(/\D/g, "") || null;
    return { situacao: st === "open" ? "conectado" : st === "connecting" ? "aguardando" : "desconectado", numero: num };
  },
  async criar(inst: string) {
    const url = await urlDosAvisos();
    /* readMessages:false — o sistema NUNCA marca nada como lido no celular da vendedora */
    const corpo: any = { instanceName: inst, qrcode: true, integration: "WHATSAPP-BAILEYS",
      rejectCall: false, groupsIgnore: true, alwaysOnline: false, readMessages: false, readStatus: false, syncFullHistory: false };
    if (url) corpo.webhook = { enabled: true, url, byEvents: false, base64: false, events: EVENTOS };
    const r = await evo("POST", "/instance/create", corpo);
    if (!r.ok) throw new Error("A Evolution não criou a conexão (" + r.status + ").");
    return r.dados;
  },
  /* liga (ou religa) os avisos numa conexão que já existe */
  async ligarAvisos(inst: string) {
    const url = await urlDosAvisos();
    if (!url) return false;
    const r = await evo("POST", "/webhook/set/" + encodeURIComponent(inst),
      { webhook: { enabled: true, url, byEvents: false, base64: false, events: EVENTOS } });
    return r.ok;
  },
  async qr(inst: string): Promise<string | null> {
    const r = await evo("GET", "/instance/connect/" + encodeURIComponent(inst));
    return (r.dados && (r.dados.base64 || r.dados.qrcode?.base64)) || null;
  },
  /* código de pareamento (8 caracteres) para quem está no próprio celular */
  async codigo(inst: string, numeroChip: string): Promise<string | null> {
    const r = await evo("GET", "/instance/connect/" + encodeURIComponent(inst) + "?number=" + encodeURIComponent(numeroChip));
    return (r.dados && (r.dados.pairingCode || r.dados.qrcode?.pairingCode)) || null;
  },
  async sair(inst: string) { await evo("DELETE", "/instance/logout/" + encodeURIComponent(inst)); },
  /* DIAGNÓSTICO (30/11): só LEITURA — a versão da Evolution (a página inicial dela diz) */
  async versao() {
    const r = await evo("GET", "/");
    const d = r.dados || {};
    return { status: r.status, versao: d.version ? String(d.version) : null };
  },
  /* DIAGNÓSTICO (30/11): só LEITURA — os avisos (webhook) que a Evolution guardou nesta conexão */
  async avisosDe(inst: string) {
    const r = await evo("GET", "/webhook/find/" + encodeURIComponent(inst));
    return { status: r.status, dados: r.dados };
  },
  async temWhatsApp(inst: string, numero: string): Promise<{ tem: boolean | null; jid: string | null }> {
    const r = await evo("POST", "/chat/whatsappNumbers/" + encodeURIComponent(inst), { numbers: [numero] });
    if (!r.ok || !Array.isArray(r.dados)) return { tem: null, jid: null };    /* não deu para conferir: segue */
    const x = r.dados[0] || {};
    return { tem: !!x.exists, jid: x.jid ? String(x.jid) : null };
  },
  async enviarTexto(inst: string, numero: string, texto: string) {
    const r = await evo("POST", "/message/sendText/" + encodeURIComponent(inst), { number: numero, text: texto, delay: 1200 });
    if (!r.ok) throw new Error("O WhatsApp recusou o envio (" + r.status + ").");
    return r.dados?.key?.id || null;
  },
  async enviarPdf(inst: string, numero: string, base64: string, arquivo: string, legenda: string) {
    const r = await evo("POST", "/message/sendMedia/" + encodeURIComponent(inst), { number: numero, mediatype: "document",
      mimetype: "application/pdf", media: base64, fileName: arquivo, caption: legenda, delay: 1200 });
    if (!r.ok) throw new Error("O WhatsApp recusou o envio do PDF (" + r.status + ").");
    return r.dados?.key?.id || null;
  },
};

/* ===================== quem é quem ===================== */
async function fichas() {
  const { data } = await sb.from("docs").select("data").eq("colecao", "config").eq("id", "usuarios").maybeSingle();
  return (data?.data?.lista || []) as any[];
}
/* pode usar o WhatsApp do sistema: ativo (01/12: o zapBloqueado da ficha não vale mais — fica só guardado) */
function podeUsar(perfil: any, ficha: any) {
  if (!perfil || perfil.ativo === false) return false;
  if (ficha && ficha.ativo === false) return false;
  return true;
}
async function pessoa(req: Request) {
  const tok = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  if (!tok) throw new Recusa("Sessão expirada — entre no sistema de novo.");
  const { data, error } = await sb.auth.getUser(tok);
  if (error || !data?.user) throw new Recusa("Sessão expirada — entre no sistema de novo.");
  const { data: p } = await sb.from("perfis").select("user_id,nome,funcao,loja,ativo,ambas").eq("user_id", data.user.id).maybeSingle();
  if (!p || p.ativo === false) throw new Recusa("Usuário inativo.");
  const f = (await fichas()).find((u) => u && u.nome === p.nome) || null;
  return { ...p, ficha: f, pode: podeUsar(p, f) };
}
function lojaPermitida(p: any, loja: string) { return !!loja && (p.ambas === true || p.loja === loja); }
/* a conexão serve na empresa aberta? quem é "ambas" usa a mesma nas duas (30/11) */
function conexaoValeNa(p: any, c: any, loja: string) { return !!c && (c.loja === loja || (p.ambas === true && lojaPermitida(p, loja))); }
function nomeInstancia(loja: string, uid: string) { return loja + "-" + uid.replace(/-/g, ""); }

async function atualizarConexao(uid: string, campos: Record<string, unknown>) {
  await sb.from("whatsapp_conexoes").update({ ...campos, atualizado_em: new Date().toISOString() }).eq("user_id", uid);
  if (typeof campos.situacao === "string") await anotarPeriodo(uid, campos.situacao === "conectado", campos.motivo as string);
}
/* "Pedir o WhatsApp conectado" (30/11): cada período fora (desconectado ou esperando o QR) fica em
   whatsapp_desconexoes, com início e fim. Idempotente: conectado fecha o aberto; fora abre um, se não houver.
   Falhar aqui nunca atrapalha conectar nem enviar. */
async function anotarPeriodo(uid: string, conectado: boolean, motivo?: string | null) {
  try {
    const agora = new Date().toISOString();
    if (conectado) {
      await sb.from("whatsapp_desconexoes").update({ fim: agora }).eq("user_id", uid).is("fim", null);
      return;
    }
    const { data: aberto } = await sb.from("whatsapp_desconexoes").select("id").eq("user_id", uid).is("fim", null).limit(1);
    if (aberto && aberto.length) return;
    const { data: c } = await sb.from("whatsapp_conexoes").select("loja").eq("user_id", uid).maybeSingle();
    if (!c) return;
    /* o índice único (um aberto por pessoa) segura duas chamadas ao mesmo tempo: a segunda só falha, sem estrago */
    await sb.from("whatsapp_desconexoes").insert({ user_id: uid, loja: c.loja, inicio: agora, motivo: motivo ? String(motivo).slice(0, 120) : null });
  } catch (e) { console.error("periodo desconectado", String((e as Error).message || e)); }
}
/* confere na Evolution e grava; caiu (estava conectado e não está mais) → aviso no sino */
async function sincronizar(c: any) {
  let e;
  try { e = await PROVEDOR.estado(c.instancia); } catch { return c; }
  const caiu = c.situacao === "conectado" && e.situacao !== "conectado";
  const campos: any = { situacao: e.situacao };
  if (e.numero) campos.numero = e.numero;
  if (e.situacao === "conectado" && c.situacao !== "conectado") { campos.conectado_em = new Date().toISOString(); campos.motivo = null; }
  if (caiu) { campos.desconectado_em = new Date().toISOString(); campos.aviso_visto = false; campos.motivo = "o WhatsApp desconectou"; }
  if (campos.situacao !== c.situacao || caiu || (e.numero && e.numero !== c.numero)) await atualizarConexao(c.user_id, campos);
  /* continua fora sem mudar: garante o período aberto (conexões que já estavam fora antes de 30/11) */
  else if (e.situacao !== "conectado") await anotarPeriodo(c.user_id, false, c.motivo);
  return { ...c, ...campos };
}
/* conexões criadas antes de 30/11 só ouviam "conexão": liga os avisos de mensagem uma vez */
async function garantirAvisos(c: any) {
  if (!c || (c.avisos_versao || 0) >= AVISOS_VERSAO) return;
  try {
    if (await PROVEDOR.existe(c.instancia) && await PROVEDOR.ligarAvisos(c.instancia)) {
      await sb.from("whatsapp_conexoes").update({ avisos_versao: AVISOS_VERSAO }).eq("user_id", c.user_id);
    }
  } catch { /* tenta de novo na próxima */ }
}
async function minhaConexao(uid: string) {
  const { data } = await sb.from("whatsapp_conexoes").select("*").eq("user_id", uid).maybeSingle();
  return data;
}
function publico(c: any) {
  if (!c) return null;
  return { loja: c.loja, situacao: c.situacao, numero: c.numero, conectado_em: c.conectado_em,
    desconectado_em: c.desconectado_em, motivo: c.motivo, aviso_visto: c.aviso_visto };
}
async function registrar(o: Record<string, unknown>) {
  const { data, error } = await sb.from("whatsapp_envios").insert(o).select("id").maybeSingle();
  if (error) console.error("registrar envio", error.message);
  return data?.id || null;
}
async function anotarFora(loja: string, p: any, motivo: string) {
  const { error } = await sb.from("whatsapp_fora").insert({ loja: loja || (p && p.loja) || "mf", user_id: p?.user_id || null,
    nome: p?.nome || "", motivo: String(motivo || "").slice(0, 300) });
  if (error) console.error("anotar fora do ar", error.message);
}

/* quantos envios na última hora (a conexão é da pessoa: soma as duas empresas) e quando libera */
async function usoDaHora(uid: string) {
  const agora = Date.now(), desde = new Date(agora - 3600e3).toISOString();
  const { data } = await sb.from("whatsapp_envios").select("criado_em").eq("user_id", uid).eq("situacao", "enviado")
    .gte("criado_em", desde).order("criado_em", { ascending: true }).limit(POR_HORA + 5);
  const L = (data || []).map((x: any) => Date.parse(x.criado_em));
  const n = L.length;
  const ultimo = n ? L[n - 1] : 0;
  const esperaS = ultimo ? Math.max(0, Math.ceil(INTERVALO_S - (agora - ultimo) / 1000)) : 0;
  /* no limite: libera quando o envio mais antigo da janela fizer 1 hora */
  const liberaEm = n >= POR_HORA ? new Date(L[n - POR_HORA] + 3600e3).toISOString() : null;
  return { enviadasHora: n, limite: POR_HORA, esperaS, liberaEm };
}

/* o número tem WhatsApp? usa o resultado guardado (30 dias) ou pergunta e guarda */
async function conferirNumero(loja: string, inst: string, numero: string) {
  const { data: g } = await sb.from("whatsapp_numeros").select("tem,conferido_em").eq("loja", loja).eq("numero", numero).maybeSingle();
  if (g && Date.now() - Date.parse(g.conferido_em) < DIAS_NUMERO * 864e5) return { tem: g.tem as boolean, em: g.conferido_em, jid: null };
  const r = await PROVEDOR.temWhatsApp(inst, numero);
  if (r.tem === null) return { tem: null, em: null, jid: null };
  const em = new Date().toISOString();
  await sb.from("whatsapp_numeros").upsert({ loja, numero, tem: r.tem, conferido_em: em });
  return { tem: r.tem, em, jid: r.jid };
}

/* ===================== enviar ===================== */
async function enviar(p: any, b: any) {
  const loja = String(b.loja || "");
  const base = { loja, user_id: p.user_id, nome: p.nome, cliente_id: b.clienteId || null, cliente_nome: b.clienteNome || null,
    telefone: String(b.telefone || ""), tipo: String(b.tipo || ""), ref_id: b.refId || null, ref_numero: b.refNumero ? String(b.refNumero) : null,
    atend_id: b.atendId ? String(b.atendId).slice(0, 80) : null };
  if (!TIPOS.includes(base.tipo)) throw new Recusa("Este envio ainda não sai pelo WhatsApp do sistema.");
  if (!p.pode) throw new Recusa("O seu WhatsApp do sistema foi bloqueado pelo Administrador.", { bloqueado: true });
  if (!lojaPermitida(p, loja)) throw new Recusa("Empresa errada para este usuário.");
  /* 1) o telefone serve? */
  const defeito = defeitoTelefone(base.telefone);
  if (defeito === "semDDD") throw new Recusa("Telefone sem DDD — complete o cadastro.", { semDDD: true });
  if (defeito === "fixo") throw new Recusa("Este telefone é fixo — não tem WhatsApp.", { fixo: true });
  if (defeito) throw new Recusa("Número inválido para o WhatsApp.", { invalido: true });
  const numero = celularBR(base.telefone)!;
  /* 2) o cadeado: o número precisa existir em algum registro da empresa aberta */
  const { data: existe, error: eCad } = await sb.rpc("whatsapp_numero_no_sistema", { p_loja: loja, p_numero: numero });
  if (eCad) throw new Error("conferência do cadastro: " + eCad.message);
  if (!existe) throw new Recusa("Este número não está em nenhum cadastro da empresa — o sistema só envia para quem está cadastrado.", { foraDoCadastro: true });
  /* 3) conectado? (não estando, a tela abre o QR Code e envia em seguida) */
  let c = await minhaConexao(p.user_id);
  if (!c) throw new Recusa("Seu WhatsApp não está conectado ao sistema.", { conectar: true });
  if (!conexaoValeNa(p, c, loja)) throw new Recusa("Seu WhatsApp está conectado na outra empresa.", { conectar: true, outraEmpresa: true });
  c = await sincronizar(c);
  if (c.situacao !== "conectado") throw new Recusa("Seu WhatsApp está desconectado.", { conectar: true });
  await garantirAvisos(c);
  /* 4) 20 s entre envios e 60 por hora */
  const uso = await usoDaHora(p.user_id);
  if (uso.liberaEm) throw new Recusa("Você chegou ao limite de " + POR_HORA + " mensagens nesta hora.", { limite: true, ...uso });
  if (uso.esperaS > 0) throw new Recusa("Espere " + uso.esperaS + " segundos entre um envio e outro.", { espera: uso.esperaS, ...uso });
  /* 5) o número tem WhatsApp? */
  const conf = await conferirNumero(loja, c.instancia, numero);
  if (conf.tem === false) {
    await registrar({ ...base, telefone: numero, situacao: "sem_whatsapp", motivo: "número sem WhatsApp" });
    throw new Recusa("Este número não tem WhatsApp.", { semWhatsapp: true, numero, conferidoEm: conf.em });
  }
  /* 6) envia */
  try {
    const id = b.pdf
      ? await PROVEDOR.enviarPdf(c.instancia, numero, String(b.pdf), String(b.arquivo || "documento.pdf"), String(b.texto || ""))
      : await PROVEDOR.enviarTexto(c.instancia, numero, String(b.texto || ""));
    const envioId = await registrar({ ...base, telefone: numero, situacao: "enviado", mensagem_id: id, jid: conf.jid });
    return { ok: true, numero, envioId, enviadoEm: new Date().toISOString(), conferidoEm: conf.em,
      enviadasHora: uso.enviadasHora + 1, limite: POR_HORA };
  } catch (e) {
    if (e instanceof ForaDoAr) throw e;
    await registrar({ ...base, telefone: numero, situacao: "falhou", motivo: String((e as Error).message || e) });
    throw new Recusa(String((e as Error).message || e));
  }
}

/* ===================== avisos da Evolution ===================== */
function lista(x: any): any[] { return Array.isArray(x) ? x : x ? [x] : []; }
/* número de quem mandou: @s.whatsapp.net; no endereço novo (@lid) o número vem à parte */
function numeroDoRemetente(x: any): string | null {
  const k = x?.key || {};
  const cand = [k.remoteJid, k.senderPn, k.remoteJidAlt, x?.senderPn, x?.sender].map((v) => String(v || ""));
  for (const j of cand) {
    if (!j || j.endsWith("@g.us") || j.includes("broadcast") || j.endsWith("@lid") || j.endsWith("@newsletter")) continue;
    const n = celularBR(j.split("@")[0]);
    if (n) return n;
  }
  return null;
}
async function avisoSituacao(con: any, dados: any) {
  for (const x of lista(dados)) {
    const id = String(x?.keyId || x?.key?.id || x?.messageId || "");
    const st = String(x?.status ?? x?.update?.status ?? "").toUpperCase();
    if (!id || !st) continue;
    const entregue = st === "DELIVERY_ACK" || st === "3", lida = st === "READ" || st === "PLAYED" || st === "4" || st === "5";
    if (!entregue && !lida) continue;
    const { data: env } = await sb.from("whatsapp_envios").select("id,entregue_em,lida_em").eq("mensagem_id", id)
      .eq("user_id", con.user_id).maybeSingle();
    if (!env) continue;
    const agora = new Date().toISOString(), campos: any = {};
    if (!env.entregue_em) campos.entregue_em = agora;              /* lida sem "entregue" antes: entregue no mesmo instante */
    if (lida && !env.lida_em) campos.lida_em = agora;
    if (Object.keys(campos).length) await sb.from("whatsapp_envios").update(campos).eq("id", env.id);
  }
}
async function avisoRecebida(con: any, dados: any) {
  for (const x of lista(dados?.messages || dados)) {
    if (!x || x.key?.fromMe) continue;                             /* o que a própria vendedora mandou */
    const numero = numeroDoRemetente(x);
    if (!numero) continue;
    const desde = new Date(Date.now() - DIAS_RESPOSTA * 864e5).toISOString();
    /* a mais NOVA enviada a esse número em 7 dias; já respondida → nada (uma resposta conta uma vez) */
    const { data: env } = await sb.from("whatsapp_envios").select("id,respondida_em,criado_em").eq("user_id", con.user_id)
      .eq("telefone", numero).eq("situacao", "enviado").gte("criado_em", desde).order("criado_em", { ascending: false }).limit(1);
    const e = env && env[0];
    if (!e || e.respondida_em) continue;
    const ts = Number(x.messageTimestamp) ? new Date(Number(x.messageTimestamp) * 1000).toISOString() : new Date().toISOString();
    if (Date.parse(ts) < Date.parse(e.criado_em)) continue;                               /* mensagem de antes do envio (sincronia atrasada) */
    const campos: any = { respondida_em: ts };
    await sb.from("whatsapp_envios").update(campos).eq("id", e.id).is("respondida_em", null);
    /* respondeu = chegou: se o aviso de entregue se perdeu, fica entregue também */
    await sb.from("whatsapp_envios").update({ entregue_em: ts }).eq("id", e.id).is("entregue_em", null);
    /* NADA da mensagem (texto, nome, foto) é guardado */
  }
}

/* ===================== diagnóstico dos avisos (30/11, só leitura) ===================== */
/* o endereço do aviso leva o segredo (?s=…): sai sempre escondido */
export function esconderSegredo(u: unknown): string | null {
  if (u === null || u === undefined || u === "") return null;
  return String(u).replace(/([?&]s=)[^&#]*/gi, "$1*****");
}
/* da resposta da Evolution, só o que interessa ao diagnóstico — nada de cabeçalhos, chaves ou ids */
export function resumoAvisos(r: { status: number; dados: any }) {
  const d = r && r.dados && typeof r.dados === "object" ? (r.dados.webhook && typeof r.dados.webhook === "object" ? r.dados.webhook : r.dados) : null;
  if (!d || !Object.keys(d).length) return { status: r ? r.status : null, guardado: false };
  const eventos = Array.isArray(d.events) ? d.events.map((e: unknown) => String(e)) : null;
  return {
    status: r.status,
    guardado: true,
    ativo: d.enabled === undefined ? null : !!d.enabled,
    eventos,
    tem_situacao_mensagem: eventos ? eventos.includes("MESSAGES_UPDATE") : null,
    tem_mensagem_recebida: eventos ? eventos.includes("MESSAGES_UPSERT") : null,
    por_evento: d.webhookByEvents ?? d.byEvents ?? null,
    base64: d.webhookBase64 ?? d.base64 ?? null,
    endereco: esconderSegredo(d.url),
    campos: Object.keys(d).filter((k) => !/header|key|token|secret|apikey/i.test(k)).sort(),   /* só os NOMES, para ver o formato */
    atualizado_em: d.updatedAt || null,
  };
}
async function diagnosticoAvisos(loja: string) {
  const { data: L } = await sb.from("whatsapp_conexoes").select("user_id,loja,nome,instancia,situacao,avisos_versao");
  const { data: P } = await sb.from("perfis").select("user_id,ambas");
  const ambas: Record<string, boolean> = {};
  (P || []).forEach((x: any) => { ambas[x.user_id] = x.ambas === true; });
  const daqui = (L || []).filter((c: any) => c.loja === loja || ambas[c.user_id]);
  const v = await PROVEDOR.versao();
  const conexoes = [];
  for (const c of daqui) {
    let avisos: unknown;
    try { avisos = resumoAvisos(await PROVEDOR.avisosDe(c.instancia)); }
    catch (e) { if (e instanceof ForaDoAr) throw e; avisos = { erro: String((e as Error).message || e).slice(0, 200) }; }
    conexoes.push({ nome: c.nome, loja: c.loja, situacao: c.situacao, avisos_versao_no_banco: c.avisos_versao, avisos });
  }
  return { ok: true, evolution: v, esperado: EVENTOS, conexoes };
}

/* ===================== tempo desconectado hoje (30/11, "Pedir o WhatsApp conectado") ===================== */
/* REGRA (ajuste dele, revisado pelo Oráculo): o tempo fora só conta ENTRE AS BATIDAS DE PONTO do dia —
   da entrada à saída, tirando o almoço (da saída para o almoço à volta). Sem batida de entrada no dia
   (férias, folga, atestado, feriado, fim de semana): não conta nada. "Bate ponto: não" na ficha: não calcula.
   As batidas são lidas como a tela de ponto lê (horaQueConta = a "hora" de cada marcação, já com o ajuste
   do Administrador), na coleção "pontos" do docs. Nada é gravado no ponto. */
/* dia de hoje em Pará de Minas (sem horário de verão desde 2019: -03:00 fixo) */
export function diaSP(agoraMs: number) { return new Date(agoraMs - 3 * 3600e3).toISOString().slice(0, 10); }
function horaDaBatida(b: any): string | null { const h = b && b.hora ? String(b.hora) : ""; return /^\d{2}:\d{2}$/.test(h) ? h : null; }
/* as faixas que contam hoje, pelas batidas: [início, fim] em ms. Sem entrada → nenhuma.
   entrada+almoço+volta+saída → duas faixas; sem as do almoço → a faixa inteira; sem a saída → até agora;
   saiu para o almoço e não voltou → só até a saída para o almoço. */
export function faixasDoPonto(ponto: any, hoje: string, agoraMs: number): number[][] {
  const em = (h: string | null) => (h ? Date.parse(hoje + "T" + h + ":00-03:00") : null);
  const ci = em(horaDaBatida(ponto && ponto.checkin)), ai = em(horaDaBatida(ponto && ponto.almocoIni));
  const af = em(horaDaBatida(ponto && ponto.almocoFim)), co = em(horaDaBatida(ponto && ponto.checkout));
  if (ci === null) return [];
  const fim = co !== null ? co : agoraMs;
  let fx: number[][];
  if (ai !== null && af !== null) fx = [[ci, ai], [af, fim]];
  else if (ai !== null) fx = [[ci, co !== null ? Math.min(ai, co) : ai]];
  else fx = [[ci, fim]];
  return fx.map(([a, b]) => [a, Math.min(b, agoraMs)]).filter(([a, b]) => b > a);
}
/* minutos fora dentro das faixas. nunca = sem conexão nenhuma: fora desde a entrada. */
export function minutosForaNasFaixas(periodos: { inicio: string; fim: string | null }[], faixas: number[][], agoraMs: number, nunca: boolean): number {
  /* períodos em ordem e juntos quando se encostam (nada conta duas vezes) */
  const ps = (nunca ? [{ ini: -Infinity, fim: agoraMs }] : (periodos || []).map((p) => ({
    ini: Date.parse(p.inicio), fim: p.fim ? Date.parse(p.fim) : agoraMs,
  }))).filter((p) => !isNaN(p.ini) && !isNaN(p.fim) && p.fim > p.ini).sort((x, y) => x.ini - y.ini);
  const juntos: { ini: number; fim: number }[] = [];
  for (const p of ps) {
    const u = juntos[juntos.length - 1];
    if (u && p.ini <= u.fim) u.fim = Math.max(u.fim, p.fim); else juntos.push({ ...p });
  }
  let ms = 0;
  for (const [a, b] of faixas) for (const p of juntos) ms += Math.max(0, Math.min(b, p.fim) - Math.max(a, p.ini));
  return Math.round(ms / 60000);
}
/* o tempo fora de uma pessoa hoje: { ponto: "ok" | "sem_ponto" | "nao_bate", minutosHoje } */
export function tempoForaHoje(ficha: any, pontoDoDia: any, periodos: { inicio: string; fim: string | null }[], agoraMs: number, nunca: boolean) {
  if (ficha && ficha.bateponto === "nao") return { ponto: "nao_bate", minutosHoje: null };
  const faixas = faixasDoPonto(pontoDoDia, diaSP(agoraMs), agoraMs);
  if (!pontoDoDia || !horaDaBatida(pontoDoDia.checkin)) return { ponto: "sem_ponto", minutosHoje: null };
  return { ponto: "ok", minutosHoje: minutosForaNasFaixas(periodos, faixas, agoraMs, nunca) };
}
/* a empresa em que a pessoa bate ponto: a do cadastro (quem é "ambas" bate só na do próprio cadastro, v572);
   cadastro sem empresa definida → vale o registro do dia que tiver a entrada */
function lojaDoPontoSrv(perfil: any, ficha: any): string {
  const ok = (l: unknown) => (l === "mf" || l === "wf" ? String(l) : "");
  return ok(ficha && ficha.loja) || ok(perfil && perfil.loja);
}
/* o ponto de hoje que vale para a pessoa, na empresa em que ela bate. PONTO DUPLICADO (revisão do Oráculo,
   30/11): pode haver DOIS documentos do mesmo dia (nascem juntos na batida de entrada; um fica completo, o
   outro só com a entrada). Eles são JUNTADOS numa batida só, sem gravar nada: entrada = a mais cedo; saída =
   a mais tarde; almoço (saída e volta) = do documento que tiver AS DUAS batidas do almoço — se nenhum tiver
   as duas, a que existir. Documento marcado duplicadoDe é ignorado. É a mesma regra que a aba Financeiro usa
   no ponto; o formato dos documentos não muda. */
export function pontoDoDiaDe(registros: { loja: string; data: any }[], perfil: any, ficha: any) {
  const nome = perfil && perfil.nome;
  const meus = (registros || []).filter((x) => x && x.data && x.data.colaborador === nome && !x.data.duplicadoDe);
  /* a empresa do ponto: a do cadastro; sem empresa definida no cadastro, a do registro que tiver a entrada */
  let lp = lojaDoPontoSrv(perfil, ficha);
  if (!lp) { const comEntrada = meus.find((x) => horaDaBatida(x.data.checkin)); lp = comEntrada ? comEntrada.loja : (meus[0] ? meus[0].loja : ""); }
  const doDia = meus.filter((x) => x.loja === lp).map((x) => x.data);
  if (!doDia.length) return null;
  const horas = (k: string) => doDia.map((d: any) => horaDaBatida(d[k])).filter((h): h is string => !!h).sort();
  const entrada = horas("checkin")[0] || null;
  const saida = horas("checkout").slice(-1)[0] || null;
  const comAlmoco = doDia.find((d: any) => horaDaBatida(d.almocoIni) && horaDaBatida(d.almocoFim));
  const almocoIni = comAlmoco ? horaDaBatida(comAlmoco.almocoIni) : (horas("almocoIni")[0] || null);
  const almocoFim = comAlmoco ? horaDaBatida(comAlmoco.almocoFim) : (horas("almocoFim")[0] || null);
  const b = (h: string | null) => (h ? { hora: h } : null);
  return { colaborador: nome, data: doDia[0].data, checkin: b(entrada), almocoIni: b(almocoIni), almocoFim: b(almocoFim), checkout: b(saida) };
}
/* quem está marcado "Pedir o WhatsApp conectado" nesta empresa (o Administrador nunca recebe o pedido) e o tempo fora hoje */
async function pedidosDaEmpresa(loja: string, P: any[], conexoes: any[]) {
  const fs = await fichas();
  const marcados = (P || []).filter((x: any) => x.ativo !== false && x.funcao !== "Administrador" && (x.loja === loja || x.ambas === true))
    .map((x: any) => ({ p: x, f: fs.find((u) => u && u.nome === x.nome) || null }))
    .filter((m) => m.f && m.f.zapPedir === true && m.f.ativo !== false);
  if (!marcados.length) return [];
  const agora = Date.now(), hoje = diaSP(agora), inicioDia = new Date(hoje + "T00:00:00-03:00").toISOString();
  const { data: D } = await sb.from("whatsapp_desconexoes").select("user_id,inicio,fim")
    .in("user_id", marcados.map((m) => m.p.user_id)).or("fim.is.null,fim.gte." + inicioDia).limit(2000);
  /* as batidas de hoje dos marcados: só LEITURA, a mesma coleção da tela de ponto */
  const { data: PT, error: ePt } = await sb.from("docs").select("loja,data").eq("colecao", "pontos")
    .eq("data->>data", hoje).in("data->>colaborador", marcados.map((m) => m.p.nome)).limit(500);
  if (ePt) throw new Error("leitura do ponto: " + ePt.message);
  return marcados.map((m) => {
    const nunca = !conexoes.some((c: any) => c.user_id === m.p.user_id);
    const meus = (D || []).filter((d: any) => d.user_id === m.p.user_id);
    const ponto = pontoDoDiaDe(PT || [], m.p, m.f);
    return { nome: m.p.nome, nunca, ...tempoForaHoje(m.f, ponto, meus, agora, nunca) };
  });
}

/* ===================== faxina ===================== */
async function faxina() {
  const { data: L } = await sb.from("whatsapp_conexoes").select("*");
  const fs = await fichas();
  let desligadas = 0, conferidas = 0;
  for (const c of L || []) {
    const { data: p } = await sb.from("perfis").select("nome,ativo").eq("user_id", c.user_id).maybeSingle();
    const f = p ? fs.find((u) => u && u.nome === p.nome) || null : null;
    if (!podeUsar(p, f)) {
      /* "colaborador inativo ou bloqueado" é o texto antigo (até a v634): já desligada, não desliga de novo */
      if (c.situacao !== "desconectado" || (c.motivo !== "colaborador inativo" && c.motivo !== "colaborador inativo ou bloqueado")) {
        try { await PROVEDOR.sair(c.instancia); } catch { /* segue */ }
        await atualizarConexao(c.user_id, { situacao: "desconectado", desconectado_em: new Date().toISOString(),
          motivo: "colaborador inativo", aviso_visto: true });
        desligadas++;
      }
      continue;
    }
    await garantirAvisos(c);
    await sincronizar(c); conferidas++;
  }
  return { ok: true, conferidas, desligadas };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  let p: any = null, loja = "";
  try {
    const url = new URL(req.url);
    const b = await req.json().catch(() => ({}));
    loja = String(b.loja || "");
    /* avisos da Evolution: conexão, situação da mensagem e mensagem recebida */
    if (url.searchParams.get("s")) {
      const c = await cfg();
      if (!c.segredo || url.searchParams.get("s") !== c.segredo) return resp({ erro: "recusado" }, 403);
      const inst = String(b.instance || b.instanceName || "");
      const { data: con } = await sb.from("whatsapp_conexoes").select("*").eq("instancia", inst).maybeSingle();
      if (!con) return resp({ ok: true });
      const ev = String(b.event || "").toLowerCase().replace(/_/g, ".");
      if (ev === "messages.update") await avisoSituacao(con, b.data);
      else if (ev === "messages.upsert") await avisoRecebida(con, b.data);
      else await sincronizar(con);
      return resp({ ok: true });
    }
    /* faxina do banco */
    if (b.acao === "faxina") {
      const c = await cfg();
      if (!c.segredo || req.headers.get("x-segredo") !== c.segredo) return resp({ erro: "recusado" }, 403);
      return resp(await faxina());
    }
    p = await pessoa(req);
    switch (b.acao) {
      case "estado": {
        let c = await minhaConexao(p.user_id);
        if (c) { c = await sincronizar(c); await garantirAvisos(c); }
        const valeAqui = conexaoValeNa(p, c, loja);
        return resp({ ok: true, pode: p.pode, ambas: p.ambas === true, valeAqui,
          conexao: publico(c && valeAqui ? { ...c, loja } : c), uso: await usoDaHora(p.user_id) });
      }
      case "conectar": {
        if (!p.pode) throw new Recusa("O seu WhatsApp do sistema foi bloqueado pelo Administrador.", { bloqueado: true });
        if (!lojaPermitida(p, loja)) throw new Recusa("Empresa errada para este usuário.");
        let c = await minhaConexao(p.user_id);
        if (c && !conexaoValeNa(p, c, loja)) {
          c = await sincronizar(c);
          if (c.situacao === "conectado") throw new Recusa("Seu WhatsApp está conectado na outra empresa. Desconecte lá primeiro.");
          await sb.from("whatsapp_conexoes").update({ loja }).eq("user_id", p.user_id);
        }
        const inst = c ? c.instancia : nomeInstancia(loja, p.user_id);
        if (!c) {
          await sb.from("whatsapp_conexoes").insert({ user_id: p.user_id, loja, nome: p.nome, instancia: inst, situacao: "aguardando",
            avisos_versao: AVISOS_VERSAO });
          c = await minhaConexao(p.user_id);
        }
        if (!(await PROVEDOR.existe(inst))) {
          await PROVEDOR.criar(inst);
          await sb.from("whatsapp_conexoes").update({ avisos_versao: AVISOS_VERSAO }).eq("user_id", p.user_id);
        } else await garantirAvisos(c);
        const e = await PROVEDOR.estado(inst);
        if (e.situacao === "conectado") { c = await sincronizar(c); return resp({ ok: true, conexao: publico({ ...c, loja }) }); }
        let qr: string | null = null, codigo: string | null = null;
        if (b.numeroChip) {
          const n = celularBR(String(b.numeroChip));
          if (!n) throw new Recusa("Digite o número do seu WhatsApp com DDD (ex.: 37 9 9999-9999).");
          codigo = await PROVEDOR.codigo(inst, n);
          if (!codigo) throw new Recusa("O WhatsApp não devolveu o código agora. Tente de novo em alguns segundos.");
        } else qr = await PROVEDOR.qr(inst);
        await atualizarConexao(p.user_id, { situacao: "aguardando", nome: p.nome, aviso_visto: true });
        return resp({ ok: true, qr, codigo, conexao: publico({ ...c, loja, situacao: "aguardando" }) });
      }
      case "desconectar": {
        const c = await minhaConexao(p.user_id);
        if (c) {
          try { await PROVEDOR.sair(c.instancia); } catch { /* segue */ }
          await atualizarConexao(p.user_id, { situacao: "desconectado", desconectado_em: new Date().toISOString(),
            motivo: "desconectado por você", aviso_visto: true });
        }
        return resp({ ok: true });
      }
      case "visto": {
        await atualizarConexao(p.user_id, { aviso_visto: true });
        return resp({ ok: true });
      }
      case "enviar":
        return resp(await enviar(p, b));
      case "conferir_numero": {
        /* 01/12: antes do envio MANUAL a tela pergunta se o telefone serve. A MESMA regra do envio automático
           (celular com DDD; número em algum cadastro DA EMPRESA ABERTA; "sem WhatsApp" conferido nos últimos 30
           dias), só para a empresa permitida da pessoa. Só LÊ: não grava nada e não fala com o WhatsApp. */
        if (!lojaPermitida(p, loja)) throw new Recusa("Empresa errada para este usuário.");
        const tel = String(b.telefone || "");
        const def = defeitoTelefone(tel);
        if (def === "semDDD") return resp({ ok: true, serve: false, semDDD: true, motivo: "Telefone sem DDD — complete o cadastro." });
        if (def === "fixo") return resp({ ok: true, serve: false, fixo: true, motivo: "Este telefone é fixo — não tem WhatsApp." });
        if (def) return resp({ ok: true, serve: false, invalido: true, motivo: "Número inválido para o WhatsApp." });
        const numero = celularBR(tel)!;
        const { data: existe, error: eCad } = await sb.rpc("whatsapp_numero_no_sistema", { p_loja: loja, p_numero: numero });
        if (eCad) throw new Error("conferência do cadastro: " + eCad.message);
        if (!existe) return resp({ ok: true, serve: false, foraDoCadastro: true, numero,
          motivo: "Este número não está em nenhum cadastro da empresa — o sistema só envia para quem está cadastrado." });
        const { data: g } = await sb.from("whatsapp_numeros").select("tem,conferido_em").eq("loja", loja).eq("numero", numero).maybeSingle();
        if (g && g.tem === false && Date.now() - Date.parse(g.conferido_em) < DIAS_NUMERO * 864e5)
          return resp({ ok: true, serve: false, semWhatsapp: true, numero, conferidoEm: g.conferido_em, motivo: "Este número não tem WhatsApp." });
        return resp({ ok: true, serve: true, numero });
      }
      case "registrar": {
        /* páginas abertas antes da v nova ainda chamam: fica anotado como antes */
        if (!TIPOS.includes(String(b.tipo)) || !lojaPermitida(p, loja)) throw new Recusa("Registro inválido.");
        await registrar({ loja, user_id: p.user_id, nome: p.nome, cliente_id: b.clienteId || null, cliente_nome: b.clienteNome || null,
          telefone: String(b.telefone || ""), tipo: String(b.tipo), ref_id: b.refId || null, ref_numero: b.refNumero ? String(b.refNumero) : null,
          situacao: "celular", motivo: b.motivo ? String(b.motivo).slice(0, 300) : null });
        return resp({ ok: true });
      }
      case "lista": {
        if (p.funcao !== "Administrador" || !lojaPermitida(p, loja)) throw new Recusa("Só o Administrador vê as conexões.");
        const { data: L } = await sb.from("whatsapp_conexoes").select("*");
        const { data: P } = await sb.from("perfis").select("user_id,nome,funcao,loja,ambas,ativo");
        const perf: Record<string, any> = {};
        (P || []).forEach((x: any) => { perf[x.user_id] = x; });
        const daqui = (L || []).filter((c: any) => c.loja === loja || (perf[c.user_id] && perf[c.user_id].ambas === true));
        const out = [];
        for (const c of daqui) out.push(await sincronizar(c));
        /* todos os ativos da empresa (e os "ambas"). 01/12: ninguém mais é bloqueado — a lista "bloqueados" vai
           vazia (páginas antigas ainda leem o campo) */
        const daEmpresa = (P || []).filter((x: any) => x.ativo !== false && (x.loja === loja || x.ambas === true));
        const bloqueados: string[] = [];
        /* 30/11: quem está marcado "Pedir o WhatsApp conectado" e quanto ficou fora hoje (a lista não falha por isso) */
        let pedidos: unknown[] = [];
        try { pedidos = await pedidosDaEmpresa(loja, P || [], L || []); } catch (e) { console.error("pedidos", String((e as Error).message || e)); }
        return resp({ ok: true, conexoes: out.map((c) => ({ nome: c.nome, ...publico(c) })),
          marcados: daEmpresa.map((x: any) => x.nome).filter((n: string) => bloqueados.indexOf(n) < 0), bloqueados, pedidos });
      }
      case "diagnostico_avisos": {
        /* 30/11: só LÊ da Evolution (versão e avisos guardados em cada conexão); não muda nada */
        if (p.funcao !== "Administrador" || !lojaPermitida(p, loja)) throw new Recusa("Só o Administrador consulta os avisos do WhatsApp.");
        return resp(await diagnosticoAvisos(loja));
      }
      case "desligar": {
        if (p.funcao !== "Administrador" || !lojaPermitida(p, loja)) throw new Recusa("Só o Administrador desliga a conexão de outra pessoa.");
        const { data: L } = await sb.from("whatsapp_conexoes").select("*").eq("nome", String(b.nome || ""));
        for (const c of L || []) {
          const { data: dono } = await sb.from("perfis").select("loja,ambas").eq("user_id", c.user_id).maybeSingle();
          if (c.loja !== loja && !(dono && dono.ambas === true)) continue;
          try { await PROVEDOR.sair(c.instancia); } catch { /* segue */ }
          await atualizarConexao(c.user_id, { situacao: "desconectado", desconectado_em: new Date().toISOString(),
            motivo: "desligado pelo Administrador", aviso_visto: true });
        }
        return resp({ ok: true });
      }
    }
    throw new Recusa("Pedido desconhecido.");
  } catch (e) {
    if (e instanceof Recusa) return resp({ ok: false, motivo: e.message, ...e.extra });
    if (e instanceof ForaDoAr) {
      console.error("whatsapp fora do ar", e.message);
      await anotarFora(loja, p, e.message);
      return resp({ ok: false, fora: true, motivo: FORA_DO_AR });
    }
    console.error("whatsapp", e);
    return resp({ ok: false, motivo: "O WhatsApp do sistema não respondeu: " + String((e as Error).message || e) });
  }
});
