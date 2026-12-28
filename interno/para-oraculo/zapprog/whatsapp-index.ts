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
//   - CONEXÃO TRAVADA (09/12): a Evolution diz "open" (conectada), mas o envio dá 500. No envio, com a
//     Evolution no ar (versão responde), é ESTA conexão que travou: fica "desconectado", motivo MOTIVO_TRAVADA,
//     aviso no sino; o "open" da Evolution não a devolve a conectado (sincronizar). "Conectar" numa travada
//     APAGA a instância da própria pessoa e cria de novo (QR/código novo). "Desconectar" e o "desligar" do
//     Administrador: o logout deu erro → apaga a instância (a da própria pessoa / as da empresa dele).
//     APAGAR (09/12, 2º ajuste): sempre logout antes (erro dele ignorado), ~2 s, e UMA tentativa de apagar
//     (404 = apagada). A Evolution recusa apagar (4xx) a instância que ela ainda vê conectada: não repete,
//     a conexão fica marcada travada e a tela recebe precisaCelular (desconectar o aparelho pelo celular).
//     Nunca se apaga instância por nome vindo da tela: só a gravada na conexão de quem tem o direito, e só
//     com o nome no formato do sistema (empresa-código da pessoa). Envios, números conferidos, períodos
//     de desconexão e históricos nunca são apagados.
//
//   - MENSAGEM PROGRAMADA COM ENVIO AUTOMÁTICO (28/12): ação "programada" (tela) e "programadas_rodar" (o banco,
//     de minuto em minuto, com o segredo). A situação mora em whatsapp_programadas, com trava por linha; a
//     atividade recebe só uma cópia. Detalhe na seção MENSAGENS PROGRAMADAS, mais abaixo.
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
/* 09/12: a conexão da pessoa travou dentro da Evolution (diz conectada, mas não envia) */
const MOTIVO_TRAVADA = "conexão travada — conecte de novo";
const TRAVADA_TXT = "A conexão do seu WhatsApp com o sistema travou. Conecte de novo (QR Code novo).";
/* 09/12 (2º ajuste): a Evolution recusou apagar a conexão — só o celular solta o aparelho do sistema */
const PRECISA_CELULAR_TXT = "Para refazer a conexão, desconecte o aparelho do sistema no seu celular: WhatsApp → " +
  "Aparelhos conectados → toque no aparelho do sistema → Desconectar. Depois toque de novo em Conectar de novo.";
const ESPERA_APAGAR_MS = 2000;   /* entre o logout e o apagar */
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
/* 09/12: o envio deu 500 com a Evolution no ar — a conexão desta pessoa travou */
class Travada extends ForaDoAr {}
/* 09/12 (2º ajuste): a Evolution respondeu e RECUSOU apagar (4xx) — não se tenta de novo */
class ApagarRecusado extends Error {}
/* só a mensagem que a Evolution devolveu, cortada em 200 caracteres (nada de cabeçalho, chave ou endereço) */
function mensagemDaEvolution(d: any): string {
  let m: any = d && (d.response?.message ?? d.message ?? d.error ?? d.texto);
  if (Array.isArray(m)) m = m.map((x: any) => (typeof x === "string" ? x : JSON.stringify(x))).join(" ");
  else if (m && typeof m === "object") m = JSON.stringify(m);
  return String(m ?? "").slice(0, 200);
}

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
  /* 09/12: logout que a Evolution recusa (4xx) também é erro — antes passava calado e a instância seguia travada */
  async sair(inst: string) {
    const r = await evo("DELETE", "/instance/logout/" + encodeURIComponent(inst));
    if (!r.ok) throw new Error("A Evolution não desconectou (" + r.status + ").");
  },
  /* 09/12: APAGA a instância na Evolution (conexão travada ou logout com erro). Quem chama já conferiu
     que a instância é da pessoa (instanciaDaPessoa). Não existir mais (404) conta como apagada.
     Recusa (4xx): registra status, mensagem e o nome da instância, e devolve ApagarRecusado (sem repetir). */
  async apagar(inst: string) {
    const r = await evo("DELETE", "/instance/delete/" + encodeURIComponent(inst));
    if (r.ok || r.status === 404) return;
    console.error("apagar recusado pela Evolution: status " + r.status + " · mensagem: " + mensagemDaEvolution(r.dados) + " · instância: " + inst);
    throw new ApagarRecusado("A Evolution não apagou a conexão (" + r.status + ").");
  },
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
/* 09/12: a instância gravada na conexão é mesmo desta pessoa? (o nome nasce empresa-código da pessoa;
   a empresa pode ter mudado depois, por isso vale qualquer uma das duas) — proteção antes de APAGAR */
export function instanciaDaPessoa(c: any): boolean {
  if (!c || !c.user_id || !c.instancia) return false;
  return ["mf", "wf"].some((l) => c.instancia === nomeInstancia(l, String(c.user_id)));
}
export function estaTravada(c: any): boolean { return !!c && c.motivo === MOTIVO_TRAVADA; }
/* 09/12 (2º ajuste): antes de APAGAR, o logout (erro dele ignorado), ~2 s, e UMA tentativa de apagar.
   A Evolution recusa apagar a instância que ela ainda vê conectada; o logout primeiro a solta.
   Quem chama já conferiu instanciaDaPessoa. jaSaiu: o logout acabou de ser tentado (sairOuApagar). */
async function apagarDepoisDoLogout(inst: string, jaSaiu = false) {
  if (!jaSaiu) {
    try { await PROVEDOR.sair(inst); }
    catch (e) { console.error("logout antes de apagar com erro (segue para apagar)", String((e as Error).message || e)); }
  }
  await new Promise((r) => setTimeout(r, ESPERA_APAGAR_MS));
  await PROVEDOR.apagar(inst);
}
/* apaga a instância da conexão (só a da própria conexão, conferida) — devolve se apagou */
async function apagarInstancia(c: any, jaSaiu = false): Promise<boolean> {
  if (!instanciaDaPessoa(c)) { console.error("apagar recusado: instância fora do formato"); return false; }
  await apagarDepoisDoLogout(c.instancia, jaSaiu);
  return true;
}
/* desconectar / desligar: tenta o logout; deu erro → apaga a instância (ao conectar, nasce uma limpa).
   Devolve o que aconteceu, para o motivo do período: "saiu", "apagada", "recusada" (a Evolution não
   apagou: precisa do celular) ou "erro". Falha ao apagar não impede marcar desconectado (fica travada). */
async function sairOuApagar(c: any): Promise<string> {
  try { await PROVEDOR.sair(c.instancia); return "saiu"; }
  catch (e1) {
    console.error("logout com erro", String((e1 as Error).message || e1));
    return await apagarComoFicou(c, true);
  }
}
/* apaga (logout antes, salvo jaSaiu) e diz como ficou — usado também na travada do desconectar/desligar */
async function apagarComoFicou(c: any, jaSaiu = false): Promise<string> {
  try { return (await apagarInstancia(c, jaSaiu)) ? "apagada" : "erro"; }
  catch (e2) {
    if (e2 instanceof ApagarRecusado) return "recusada";
    console.error("apagar com erro", String((e2 as Error).message || e2)); return "erro";
  }
}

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
  /* 09/12: conexão travada não volta a "conectado" só porque a Evolution diz "open" — só depois de
     "Conectar de novo" (que apaga e cria a instância e limpa a marca) e da leitura do QR/código */
  if (estaTravada(c) && c.situacao === "desconectado") { await anotarPeriodo(c.user_id, false, c.motivo); return c; }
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
    desconectado_em: c.desconectado_em, motivo: c.motivo, aviso_visto: c.aviso_visto, travada: estaTravada(c) };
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

/* 09/12: a Evolution responde? (a página inicial dela, só leitura). Qualquer resposta abaixo de 500 = no ar. */
async function evolutionNoAr(): Promise<boolean> {
  try { const v = await PROVEDOR.versao(); return v.status < 500; } catch { return false; }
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
    if (e instanceof ForaDoAr) {
      /* 09/12: a conexão diz "conectado" e o envio deu 500. A Evolution em si está no ar? (só leitura) */
      if (await evolutionNoAr()) {
        try {
          await atualizarConexao(p.user_id, { situacao: "desconectado", motivo: MOTIVO_TRAVADA,
            desconectado_em: new Date().toISOString(), aviso_visto: false });
        } catch (eM) { console.error("marcar travada", String((eM as Error).message || eM)); }
        throw new Travada(String((e as Error).message || e) + " (conexão travada)");
      }
      throw e;
    }
    await registrar({ ...base, telefone: numero, situacao: "falhou", motivo: String((e as Error).message || e) });
    throw new Recusa(String((e as Error).message || e));
  }
}

/* ===================== MENSAGENS PROGRAMADAS (28/12, envio automático — plano aprovado pelo Wagner) =====================
   A atividade de follow-up continua no docs; a SITUAÇÃO mora em whatsapp_programadas (supabase/whatsapp-programadas.sql),
   que só esta função muda, sempre com UPDATE condicional (código + versão + situação permitida): duas chamadas ao
   mesmo tempo nunca pegam a mesma mensagem. A atividade recebe uma cópia (zapPrg*) e o histórico pela
   whatsapp_prog_espelho, que mescla campos — nunca troca o documento inteiro.
   Horário: 7h às 21h de Brasília, sem domingo nem feriado da empresa (config/feriados; sem a lista, os nacionais);
   sábado envia normal. Fora disso, espera a próxima abertura (7h do próximo dia útil).
   Aviso (WhatsApp desconectado): 30 min antes; se isso cair antes das 7h, às 20h do último dia antes da mensagem
   que não seja domingo/feriado; se esse dia ficar a mais de 48 h, às 7h do próprio dia da mensagem. Um por mensagem.
   Desconectado ou fora do ar na hora: tenta de 5 em 5 minutos por até 2 horas; depois, "precisa de você".
   Uma mensagem por conexão a cada minuto (o robô roda de minuto em minuto): cabe nos 20 s e nos 60 por hora. */
const PROG_TENTA_MIN = 5, PROG_TENTA_H = 2, PROG_ENVIANDO_MIN = 10;
const HORA_ABRE = "07:00", HORA_FECHA = "21:00", AVISO_ANTES_MIN = 30, AVISO_VESPERA = "20:00", AVISO_MAX_H = 48;
const FERIADOS_NACIONAIS = ["2026-01-01", "2026-04-03", "2026-04-21", "2026-05-01", "2026-09-07", "2026-10-12", "2026-11-02",
  "2026-11-15", "2026-11-20", "2026-12-25", "2027-01-01", "2027-03-26", "2027-04-21", "2027-05-01", "2027-09-07", "2027-10-12",
  "2027-11-02", "2027-11-15", "2027-11-20", "2027-12-25"];
const SIT_NOME: Record<string, string> = { programada: "programada", enviando: "sendo enviada", enviada: "já enviada",
  tentando: "tentando de novo", precisa: "esperando você", cancelada: "cancelada", excluida: "excluída" };
/* o que cada ação pede (a tabela aprovada) */
const PROG_OPS: Record<string, string[]> = {
  editar: ["programada", "tentando", "precisa"],
  auto: ["programada", "tentando"],
  cancelar: ["programada", "tentando", "precisa"],
  excluir: ["programada", "tentando", "precisa", "cancelada"],
  enviar_agora: ["programada", "tentando", "precisa"],
  reprogramar: ["programada", "tentando", "precisa", "cancelada"],
};

/* ---- horas em Brasília (-03:00 fixo desde 2019) ---- */
export function partesSP(ms: number) {
  const d = new Date(ms - 3 * 3600e3);
  return { dia: d.toISOString().slice(0, 10), hora: d.getUTCHours(), min: d.getUTCMinutes(), dow: d.getUTCDay() };
}
export function msSP(dia: string, hm: string) { return Date.parse(dia + "T" + hm + ":00-03:00"); }
function somaDiaSP(dia: string, n: number) { const d = new Date(dia + "T12:00:00Z"); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); }
function hmSP(ms: number) { const p = partesSP(ms); return String(p.hora).padStart(2, "0") + ":" + String(p.min).padStart(2, "0"); }
function dataCurtaSP(ms: number) { const d = partesSP(ms).dia; return d.slice(8, 10) + "/" + d.slice(5, 7); }
/* o carimbo do histórico, como o sistema grava (agoraCarimbo: "AAAA-MM-DD HH:MM") */
export function carimboSP(ms: number) { return partesSP(ms).dia + " " + hmSP(ms); }
export function diaUtilZap(dia: string, fer: Set<string>) { return new Date(dia + "T12:00:00Z").getUTCDay() !== 0 && !fer.has(dia); }
/* a primeira hora em que a mensagem pode sair, a partir de ms */
export function horaEfetiva(ms: number, fer: Set<string>): number {
  let dia = partesSP(ms).dia, t = ms;
  for (let i = 0; i < 40; i++) {
    if (diaUtilZap(dia, fer)) {
      const abre = msSP(dia, HORA_ABRE), fecha = msSP(dia, HORA_FECHA);
      if (t < abre) return abre;
      if (t < fecha) return t;
    }
    dia = somaDiaSP(dia, 1); t = msSP(dia, HORA_ABRE);
  }
  return t;
}
/* quando avisar (WhatsApp desconectado), para uma mensagem que sai em "envia" (já dentro do horário) */
export function horaDoAviso(envia: number, fer: Set<string>): number {
  const a = envia - AVISO_ANTES_MIN * 60e3, pa = partesSP(a), pe = partesSP(envia);
  if (pa.dia === pe.dia && a >= msSP(pe.dia, HORA_ABRE)) return a;
  let d = somaDiaSP(pe.dia, -1);
  for (let i = 0; i < 40 && !diaUtilZap(d, fer); i++) d = somaDiaSP(d, -1);
  const v = msSP(d, AVISO_VESPERA);
  if (envia - v > AVISO_MAX_H * 3600e3) return msSP(pe.dia, HORA_ABRE);
  return v;
}
/* texto curto de quando sai: "às 09:00" no mesmo dia do aviso; senão "em 29/12 às 07:10" */
function quandoTexto(envia: number, ref: number) {
  return (partesSP(envia).dia === partesSP(ref).dia ? "" : "em " + dataCurtaSP(envia) + " ") + "às " + hmSP(envia);
}
async function feriadosZap(loja: string): Promise<Set<string>> {
  const { data } = await sb.from("docs").select("data").eq("colecao", "config").eq("id", loja === "wf" ? "wf:feriados" : "feriados").maybeSingle();
  const L = data && data.data && data.data.lista;
  if (!Array.isArray(L)) return new Set(FERIADOS_NACIONAIS);
  return new Set(L.filter((f: any) => f && String(f.ativo) !== "false" && f.data).map((f: any) => String(f.data)));
}
function h(por: string, texto: string, agoraMs = Date.now()) { return { quando: carimboSP(agoraMs), por, texto }; }
function cortaTxt(t: string, n = 300) { t = String(t || ""); return t.length > n ? t.slice(0, n - 1) + "…" : t; }

/* ---- a linha da mensagem ---- */
async function lerProg(id: string) {
  const { data } = await sb.from("whatsapp_programadas").select("*").eq("id", id).maybeSingle();
  return data;
}
/* muda a mensagem SÓ se ninguém mudou antes (versão) e se a situação ainda é uma das permitidas */
async function mudarProg(row: any, campos: Record<string, unknown>, permitidas: string[], hist: any[] = []) {
  const novo: Record<string, unknown> = { ...campos, versao: (row.versao || 1) + 1, atualizado_em: new Date().toISOString() };
  if (hist.length) novo.historico = [...(Array.isArray(row.historico) ? row.historico : []), ...hist];
  const { data, error } = await sb.from("whatsapp_programadas").update(novo).eq("id", row.id).eq("versao", row.versao || 1)
    .in("situacao", permitidas).select("*");
  if (error) throw new Error("mensagem programada: " + error.message);
  return data && data[0] ? data[0] : null;
}
/* a cópia na atividade: os campos de sempre + os de cada situação, e o histórico */
export function camposDoc(row: any): Record<string, unknown> {
  return { zapPrgV2: true, zapPrgSit: row.situacao, zapPrgAuto: !!row.automatico, zapPrgMotivo: row.motivo || "",
    zapPrgParaAdm: !!row.para_adm, zapPrgEnviaEm: row.envia_em, zapPrgAvisoDado: row.aviso_dado_em || null,
    zapPrgTentativas: row.tentativas || 0, zapPrgRemetente: row.remetente, zapPrgVersao: row.versao };
}
async function espelho(row: any, extra: Record<string, unknown> = {}, hist: any[] = []) {
  const { error } = await sb.rpc("whatsapp_prog_espelho", { p_loja: row.loja, p_id: row.id,
    p_campos: { ...camposDoc(row), ...extra }, p_hist: hist });
  if (error) console.error("espelho da mensagem programada", error.message);
}
async function docAtividade(loja: string, id: string) {
  const { data } = await sb.from("docs").select("loja,data").eq("colecao", "atendimentos").eq("id", id).maybeSingle();
  if (!data || data.loja !== loja) return null;
  return data.data || {};
}
/* o perfil (e a ficha) de uma pessoa pelo nome — quem envia */
async function perfilPorNome(nome: string) {
  const { data: p } = await sb.from("perfis").select("user_id,nome,funcao,loja,ativo,ambas").eq("nome", nome).maybeSingle();
  if (!p) return null;
  const f = (await fichas()).find((u) => u && u.nome === p.nome) || null;
  return { ...p, ficha: f, pode: podeUsar(p, f) };
}
/* o telefone do envio: o 1º preenchido do cadastro (regra da v692); sem cadastro, o guardado na mensagem */
async function telefoneDaProg(row: any) {
  if (row.cliente_id) {
    const { data } = await sb.from("docs").select("loja,data").eq("colecao", "clientes").eq("id", row.cliente_id).maybeSingle();
    const c = data && data.loja === row.loja ? data.data : null;
    if (c) for (const k of ["tel", "tel2", "tel3", "tel4"]) if (String(c[k] || "").replace(/\D/g, "")) return String(c[k]);
  }
  return String(row.telefone || "");
}
function podeMexerProg(p: any, row: any) {
  return lojaPermitida(p, row.loja) && (p.nome === row.programou || p.nome === row.remetente || p.funcao === "Administrador");
}
function recusaSituacao(sit: string) {
  if (sit === "enviando") return "A mensagem está sendo enviada agora — não dá para mexer nela.";
  if (sit === "enviada") return "A mensagem já foi enviada — não dá para mexer nela.";
  if (sit === "excluida") return "A mensagem foi excluída.";
  return "Com a mensagem " + (SIT_NOME[sit] || sit) + ", isto não pode ser feito.";
}

/* ---- o envio de UMA mensagem já pega ("enviando") ----
   robo: true = o robô (todas as conferências); false = "Enviar agora" de quem clicou (envia pelo WhatsApp dele;
   sem a janela de horário e sem a conferência da resposta do cliente — é a pessoa que decide).
   Devolve { fim, ... }: enviada | tentando | precisa | voltar (devolve à situação de antes, sem contar) | cancelada | adiada */
async function enviarProgramada(row: any, quem: any, robo: boolean, agoraMs: number): Promise<any> {
  const doc = await docAtividade(row.loja, row.id);
  if (!doc || doc.zapEnviadoEm || doc.finalizado === true || doc.status === "cancelada" || doc.status === "finalizado")
    return { fim: "cancelada", motivo: "A atividade da mensagem foi finalizada ou cancelada fora da tela de mensagens." };
  if (robo) {
    /* a atividade foi mexida pela agenda (dia, hora, quem envia ou texto): a mensagem segue a atividade e espera */
    const qDoc = doc.data ? msSP(String(doc.data), String(doc.inicio || "09:00")) : NaN;
    const mudou = (!isNaN(qDoc) && qDoc !== Date.parse(row.quando)) || (doc.colaborador && doc.colaborador !== row.remetente) ||
      (typeof doc.zapMsg === "string" && doc.zapMsg.trim() && doc.zapMsg !== row.texto);
    if (mudou) return { fim: "adiada", sync: { quando: isNaN(qDoc) ? row.quando : new Date(qDoc).toISOString(),
      remetente: doc.colaborador || row.remetente, texto: typeof doc.zapMsg === "string" && doc.zapMsg.trim() ? doc.zapMsg : row.texto } };
    if (!quem || !quem.pode) return { fim: "precisa", paraAdm: true,
      motivo: "Quem ia enviar (" + row.remetente + ") não está mais ativo na empresa." };
    if (!lojaPermitida(quem, row.loja)) return { fim: "precisa", paraAdm: true,
      motivo: "Quem ia enviar (" + row.remetente + ") não trabalha mais nesta empresa." };
  }
  const tel = await telefoneDaProg(row);
  const def = defeitoTelefone(tel);
  if (def === "semDDD") return { fim: "precisa", motivo: "Telefone sem DDD — complete o cadastro.", semDDD: true };
  if (def === "fixo") return { fim: "precisa", motivo: "Este telefone é fixo — não tem WhatsApp.", fixo: true };
  if (def) return { fim: "precisa", motivo: "Número inválido para o WhatsApp.", invalido: true };
  const numero = celularBR(tel)!;
  if (robo) {
    const { data: rec } = await sb.from("whatsapp_recebidas").select("ultima_em").eq("user_id", quem.user_id).eq("numero", numero).maybeSingle();
    if (rec && Date.parse(rec.ultima_em) > Date.parse(row.programada_em))
      return { fim: "precisa", respondeu: true, motivo: "O cliente mandou mensagem depois que ela foi programada — leia a conversa antes de enviar." };
  }
  const { data: existe, error: eCad } = await sb.rpc("whatsapp_numero_no_sistema", { p_loja: row.loja, p_numero: numero });
  if (eCad) throw new Error("conferência do cadastro: " + eCad.message);
  if (!existe) return { fim: "precisa", foraDoCadastro: true,
    motivo: "Este número não está em nenhum cadastro da empresa — o sistema só envia para quem está cadastrado." };
  let c = await minhaConexao(quem.user_id);
  if (!c || !conexaoValeNa(quem, c, row.loja)) return { fim: "tentando", conectar: true, motivo: "o WhatsApp de " + quem.nome + " não está conectado" };
  c = await sincronizar(c);
  if (c.situacao !== "conectado") return { fim: "tentando", conectar: true, motivo: "o WhatsApp de " + quem.nome + " está desconectado" };
  await garantirAvisos(c);
  const uso = await usoDaHora(quem.user_id);
  if (uso.liberaEm) return { fim: "voltar", limite: true, ...uso, motivo: "limite de " + POR_HORA + " mensagens nesta hora" };
  if (uso.esperaS > 0) return { fim: "voltar", espera: uso.esperaS, ...uso, motivo: "espera de " + uso.esperaS + " s entre envios" };
  const conf = await conferirNumero(row.loja, c.instancia, numero);
  const base = { loja: row.loja, user_id: quem.user_id, nome: quem.nome, cliente_id: row.cliente_id || null,
    cliente_nome: row.cliente_nome || null, tipo: "followup", ref_id: row.id, atend_id: String(row.id).slice(0, 80) };
  if (conf.tem === false) {
    await registrar({ ...base, telefone: numero, situacao: "sem_whatsapp", motivo: "número sem WhatsApp" });
    return { fim: "precisa", semWhatsapp: true, motivo: "Este número não tem WhatsApp." };
  }
  try {
    const id = await PROVEDOR.enviarTexto(c.instancia, numero, String(row.texto || ""));
    const envioId = await registrar({ ...base, telefone: numero, situacao: "enviado", mensagem_id: id, jid: conf.jid });
    return { fim: "enviada", envioId, numero, por: quem.nome };
  } catch (e) {
    if (e instanceof ForaDoAr) {
      if (await evolutionNoAr()) {
        try {
          await atualizarConexao(quem.user_id, { situacao: "desconectado", motivo: MOTIVO_TRAVADA,
            desconectado_em: new Date().toISOString(), aviso_visto: false });
        } catch (eM) { console.error("marcar travada", String((eM as Error).message || eM)); }
        return { fim: "tentando", travada: true, motivo: "a conexão do WhatsApp de " + quem.nome + " travou" };
      }
      await anotarFora(row.loja, quem, String((e as Error).message || e));
      return { fim: "tentando", fora: true, motivo: "o WhatsApp do sistema está fora do ar" };
    }
    await registrar({ ...base, telefone: numero, situacao: "falhou", motivo: String((e as Error).message || e) });
    return { fim: "precisa", motivo: String((e as Error).message || e) };
  }
}

/* grava o resultado de um envio (a mensagem está "enviando", pega por esta chamada) */
async function fecharEnvio(row: any, r: any, robo: boolean, quemClicou: string, agoraMs: number) {
  const ag = new Date(agoraMs).toISOString(), solta = { enviando_desde: null, enviando_por: null, situacao_antes: null };
  if (r.fim === "enviada") {
    const txt = robo ? "Enviada automaticamente às " + hmSP(agoraMs) + " pelo WhatsApp de " + r.por
      : "Enviada por " + quemClicou + " às " + hmSP(agoraMs) + " (Enviar agora) pelo WhatsApp de " + r.por;
    const hi = [h(robo ? "Robô do WhatsApp" : quemClicou, txt, agoraMs)];
    const n = await mudarProg(row, { ...solta, situacao: "enviada", envio_id: r.envioId ? String(r.envioId) : null, enviada_em: ag,
      enviada_por: r.por, enviada_auto: robo, motivo: null, para_adm: false }, ["enviando"], hi);
    const extra = { zapEnviadoEm: carimboSP(agoraMs), zapEnviadoPor: r.por, zapPrgEnviadaAuto: robo,
      finalizado: true, status: "finalizado", situacao: "concluida" };
    if (n) {
      await espelho(n, extra, hi);
      /* o "Enviar agora" devolve à tela exatamente o que entrou na atividade (fora da resposta em JSON da linha) */
      Object.defineProperty(n, "__espelho", { value: { extra, hi }, enumerable: false });
    }
    return n;
  }
  if (r.fim === "voltar") {
    const n = await mudarProg(row, { ...solta, situacao: row.situacao_antes || "programada" }, ["enviando"]);
    return n;
  }
  if (r.fim === "cancelada") {
    const hi = [h("Robô do WhatsApp", "Não enviada: " + r.motivo, agoraMs)];
    const n = await mudarProg(row, { ...solta, situacao: "cancelada", motivo: r.motivo }, ["enviando"], hi);
    if (n) await espelho(n, {}, hi);
    return n;
  }
  if (r.fim === "adiada") {
    const fer = await feriadosZap(row.loja);
    const q = Date.parse(r.sync.quando), ef = horaEfetiva(q, fer);
    const hi = [h("Robô do WhatsApp", "A atividade foi mudada na agenda: a mensagem segue a atividade (" +
      dataCurtaSP(q) + " " + hmSP(q) + ", pelo WhatsApp de " + r.sync.remetente + ").", agoraMs)];
    const n = await mudarProg(row, { ...solta, situacao: row.situacao_antes || "programada", quando: r.sync.quando,
      envia_em: new Date(ef).toISOString(), aviso_em: new Date(horaDoAviso(ef, fer)).toISOString(), aviso_dado_em: null,
      remetente: r.sync.remetente, texto: r.sync.texto }, ["enviando"], hi);
    if (n) await espelho(n, {}, hi);
    return n;
  }
  if (r.fim === "tentando" && robo) {
    const primeira = row.primeira_falha_em ? Date.parse(row.primeira_falha_em) : agoraMs;
    if (agoraMs - primeira >= PROG_TENTA_H * 3600e3) {
      r = { fim: "precisa", motivo: "Não saiu em " + PROG_TENTA_H + " horas de tentativas: " + r.motivo + "." };
    } else {
      const hi = (row.tentativas || 0) === 0
        ? [h("Robô do WhatsApp", "Não saiu às " + hmSP(agoraMs) + ": " + r.motivo + ". Tentando de novo a cada " + PROG_TENTA_MIN +
          " minutos por até " + PROG_TENTA_H + " horas.", agoraMs)] : [];
      const n = await mudarProg(row, { ...solta, situacao: "tentando", tentativas: (row.tentativas || 0) + 1,
        primeira_falha_em: new Date(primeira).toISOString(), proxima_em: new Date(agoraMs + PROG_TENTA_MIN * 60e3).toISOString(),
        motivo: r.motivo }, ["enviando"], hi);
      if (n) await espelho(n, {}, hi);
      return n;
    }
  }
  if (r.fim === "tentando") {
    /* "Enviar agora" com o WhatsApp de quem clicou desconectado: nada muda; a tela abre o QR e tenta de novo */
    return await mudarProg(row, { ...solta, situacao: row.situacao_antes || "programada" }, ["enviando"]);
  }
  /* precisa de você */
  const hi = [h(robo ? "Robô do WhatsApp" : quemClicou, "Não enviada: " + r.motivo, agoraMs)];
  const n = await mudarProg(row, { ...solta, situacao: "precisa", motivo: r.motivo, para_adm: !!r.paraAdm }, ["enviando"], hi);
  if (n) await espelho(n, {}, hi);
  return n;
}

/* pega UMA mensagem (marca "enviando") — só uma chamada consegue */
async function pegarProg(row: any, por: string, permitidas: string[]) {
  return await mudarProg(row, { situacao: "enviando", enviando_desde: new Date().toISOString(), enviando_por: por,
    situacao_antes: row.situacao }, permitidas);
}

/* ---- o aviso no celular: o MESMO caminho dos lembretes de ponto (função lembrete-ponto) ---- */
async function avisarCelular(nome: string, titulo: string, texto: string): Promise<string> {
  try {
    const r = await fetch(SUPA_URL + "/functions/v1/lembrete-ponto", { method: "POST",
      headers: { "Content-Type": "application/json", "Authorization": "Bearer " + SUPA_SR, "apikey": SUPA_SR },
      body: JSON.stringify({ zap: true, avisos: [{ nome, titulo, texto, abrir: "zapprog" }] }), signal: AbortSignal.timeout(20000) });
    const t = await r.text();
    return (r.ok ? "" : "erro " + r.status + " ") + t.slice(0, 200);
  } catch (e) { return "erro " + String((e as Error).message || e).slice(0, 150); }
}

/* ---- o robô (de minuto em minuto, chamado pelo banco quando há o que fazer) ---- */
export async function rodarProgramadas(agoraMs = Date.now()) {
  const ag = new Date(agoraMs).toISOString();
  const out = { presas: 0, avisos: 0, enviadas: 0, tentando: 0, precisa: 0, adiadas: 0, outras: 0 };
  const T = () => sb.from("whatsapp_programadas");
  /* 1) presa em "enviando" (a função caiu no meio): nunca reenvia sozinha — vai para "precisa de você" */
  const { data: presas } = await T().select("*").eq("situacao", "enviando").lt("enviando_desde", new Date(agoraMs - PROG_ENVIANDO_MIN * 60e3).toISOString()).limit(100);
  for (const r of presas || []) {
    const hi = [h("Robô do WhatsApp", "O envio não confirmou. Confira no WhatsApp se a mensagem saiu antes de enviar de novo.", agoraMs)];
    const n = await mudarProg(r, { situacao: "precisa", motivo: "O envio não confirmou — confira no WhatsApp antes de enviar de novo.",
      enviando_desde: null, enviando_por: null, situacao_antes: null }, ["enviando"], hi);
    if (n) { out.presas++; await espelho(n, {}, hi); }
  }
  const ferCache: Record<string, Set<string>> = {};
  const fer = async (l: string) => ferCache[l] || (ferCache[l] = await feriadosZap(l));
  const pessoas: Record<string, any> = {};
  const pessoa = async (nome: string) => (nome in pessoas ? pessoas[nome] : (pessoas[nome] = await perfilPorNome(nome)));
  /* 2) avisos (nunca entre 21h e 7h) */
  const sp = partesSP(agoraMs);
  if (agoraMs >= msSP(sp.dia, HORA_ABRE) && agoraMs < msSP(sp.dia, HORA_FECHA)) {
    const { data: av } = await T().select("*").in("situacao", ["programada", "tentando"]).eq("automatico", true)
      .is("aviso_dado_em", null).lte("aviso_em", ag).limit(200);
    for (const r of av || []) {
      try {
        if (Date.parse(r.envia_em) <= agoraMs) { await mudarProg(r, { aviso_dado_em: ag, aviso_resultado: "passou a hora" }, ["programada", "tentando"]); continue; }
        const quem = await pessoa(r.remetente);
        let conectado = false;
        if (quem && quem.pode) {
          let c = await minhaConexao(quem.user_id);
          if (c && conexaoValeNa(quem, c, r.loja)) { try { c = await sincronizar(c); } catch { /* segue */ } conectado = c.situacao === "conectado"; }
        }
        if (conectado) { await mudarProg(r, { aviso_dado_em: ag, aviso_resultado: "conectado: sem aviso" }, ["programada", "tentando"]); continue; }
        const texto = "Conecte o seu WhatsApp para enviar a mensagem programada para " + (r.cliente_nome || "o cliente") + " " +
          quandoTexto(Date.parse(r.envia_em), agoraMs) + ".";
        /* primeiro marca (um aviso por mensagem, mesmo com dois robôs); depois manda */
        const hi = [h("Robô do WhatsApp", "Aviso a " + r.remetente + ": " + texto, agoraMs)];
        const n = await mudarProg(r, { aviso_dado_em: ag, aviso_resultado: "avisando" }, ["programada", "tentando"], hi);
        if (!n) continue;
        out.avisos++;
        const res = quem ? await avisarCelular(r.remetente, "Mensagem programada", texto) : "sem cadastro";
        await sb.from("whatsapp_programadas").update({ aviso_resultado: cortaTxt(res || "ok", 300) }).eq("id", r.id);
        await espelho(n, {}, hi);
      } catch (e) { console.error("aviso programada", String((e as Error).message || e)); }
    }
  }
  /* 3) os envios: uma mensagem por pessoa a cada rodada (o robô roda de minuto em minuto) */
  const { data: L1 } = await T().select("*").eq("situacao", "programada").eq("automatico", true).lte("envia_em", ag).order("envia_em", { ascending: true }).limit(200);
  const { data: L2 } = await T().select("*").eq("situacao", "tentando").lte("proxima_em", ag).order("proxima_em", { ascending: true }).limit(200);
  const fila = [...(L1 || []), ...(L2 || [])].sort((a, b) => Date.parse(a.envia_em) - Date.parse(b.envia_em));
  const jaFoi = new Set<string>();
  for (const r0 of fila) {
    if (jaFoi.has(r0.remetente)) continue;
    try {
      const f = await fer(r0.loja);
      /* a) fora do horário (madrugada, domingo, feriado): espera a próxima abertura */
      const ef = horaEfetiva(agoraMs, f);
      if (ef > agoraMs + 1000) {
        const hi = [h("Robô do WhatsApp", "Fora do horário de envio: espera até " + dataCurtaSP(ef) + " às " + hmSP(ef) + ".", agoraMs)];
        const campos: Record<string, unknown> = r0.situacao === "tentando" ? { proxima_em: new Date(ef).toISOString() } : { envia_em: new Date(ef).toISOString() };
        const n = await mudarProg(r0, campos, [r0.situacao], hi);
        if (n) { out.adiadas++; await espelho(n, {}, hi); }
        continue;
      }
      /* g) a trava: marca "enviando" — se outra rodada pegou antes, esta não consegue */
      const r = await pegarProg(r0, "robo", [r0.situacao]);
      if (!r) { out.outras++; continue; }
      jaFoi.add(r0.remetente);
      let res: any;
      try { res = await enviarProgramada(r, await pessoa(r.remetente), true, agoraMs); }
      catch (e) {
        if (e instanceof ForaDoAr) res = { fim: "tentando", fora: true, motivo: "o WhatsApp do sistema está fora do ar" };
        else res = { fim: "tentando", motivo: "erro no servidor: " + cortaTxt(String((e as Error).message || e), 120) };
      }
      const n = await fecharEnvio(r, res, true, "", agoraMs);
      const s = n ? n.situacao : "";
      if (s === "enviada") out.enviadas++; else if (s === "tentando") out.tentando++; else if (s === "precisa") out.precisa++;
      else if (res.fim === "adiada") out.adiadas++; else out.outras++;
    } catch (e) { console.error("robô das programadas", String((e as Error).message || e)); }
  }
  return { ok: true, ...out };
}

/* ---- as ações de quem está no sistema ---- */
function dadosHora(b: any) {
  const data = String(b.data || ""), hora = String(b.hora || "");
  if (!/^\d{4}-\d{2}-\d{2}$/.test(data) || !/^\d{2}:\d{2}$/.test(hora)) throw new Recusa("Escolha o dia e a hora.");
  return { data, hora, ms: msSP(data, hora) };
}
async function remetenteValido(nome: string, loja: string) {
  const q = await perfilPorNome(nome);
  if (!q || !q.pode) throw new Recusa("Quem vai enviar (" + nome + ") não está ativo.");
  if (!lojaPermitida(q, loja)) throw new Recusa("Quem vai enviar (" + nome + ") não é desta empresa.");
  return q;
}
async function situacaoConexaoDe(nome: string, loja: string) {
  const q = await perfilPorNome(nome);
  if (!q) return "sem cadastro";
  let c = await minhaConexao(q.user_id);
  if (!c || !conexaoValeNa(q, c, loja)) return "desconectado";
  try { c = await sincronizar(c); } catch { /* fica o que está gravado */ }
  return c.situacao;
}
export async function acaoProgramada(p: any, b: any, agoraMs = Date.now()) {
  const loja = String(b.loja || ""), op = String(b.op || ""), id = String(b.id || "");
  if (!lojaPermitida(p, loja)) throw new Recusa("Empresa errada para este usuário.");
  if (op === "conexao_de") return { ok: true, situacao: await situacaoConexaoDe(String(b.nome || ""), loja) };
  if (op === "lista") {
    const { data } = await sb.from("whatsapp_programadas").select("*").eq("loja", loja).order("envia_em", { ascending: false }).limit(1000);
    return { ok: true, lista: data || [] };
  }
  if (!id) throw new Recusa("Mensagem sem código.");
  if (op === "ler") {
    const a = await lerProg(id);
    if (!a || a.loja !== loja) return { ok: true, prog: null };
    return { ok: true, prog: a, doc: camposDoc(a), pode: podeMexerProg(p, a) };
  }
  const ag = new Date(agoraMs).toISOString();
  if (op === "criar") {
    const doc = await docAtividade(loja, id);
    if (!doc || !doc.zapProgramado) throw new Recusa("A atividade da mensagem não foi encontrada nesta empresa.");
    if (doc.zapEnviadoEm || doc.finalizado === true || doc.status === "cancelada" || doc.status === "finalizado")
      throw new Recusa("Esta mensagem já foi enviada, finalizada ou cancelada.");
    if (!(p.nome === doc.criadoPor || p.nome === doc.colaborador || p.funcao === "Administrador"))
      throw new Recusa("Só quem programou, quem vai enviar e o Administrador mexem nesta mensagem.");
    if (await lerProg(id)) throw new Recusa("Esta mensagem já está no envio automático.");
    const texto = String(doc.zapMsg || "").trim();
    if (!texto) throw new Recusa("A mensagem está sem texto.");
    const remetente = String(doc.colaborador || p.nome);
    await remetenteValido(remetente, loja);
    const quando = msSP(String(doc.data), String(doc.inicio || "09:00"));
    if (isNaN(quando)) throw new Recusa("A mensagem está sem dia ou hora.");
    const f = await feriadosZap(loja), ef = horaEfetiva(Math.max(quando, agoraMs), f);
    const antiga = b.antiga === true, auto = b.automatico !== false;
    const hi = [h(p.nome, antiga
      ? "Envio automático ligado por " + p.nome + " (mensagem programada antes desta versão)."
      : "Programada por " + p.nome + " para " + dataCurtaSP(quando) + " às " + hmSP(quando) + ", pelo WhatsApp de " + remetente +
        (auto ? " — envio automático na hora marcada." : " — envio com 1 clique (sem automático)."), agoraMs)];
    if (ef !== quando && ef > quando) hi.push(h(p.nome, "Fora do horário de envio (7h às 21h, sem domingo e feriado): sai em " +
      dataCurtaSP(ef) + " às " + hmSP(ef) + ".", agoraMs));
    const row = { id, loja, cliente_id: doc.clienteId || null, cliente_nome: doc.cliente || null, telefone: doc.tel || null, texto,
      quando: new Date(quando).toISOString(), envia_em: new Date(ef).toISOString(), aviso_em: new Date(horaDoAviso(ef, f)).toISOString(),
      automatico: auto, situacao: "programada", remetente, programou: String(doc.criadoPor || p.nome), programada_em: ag,
      versao: 1, historico: hi };
    const { error } = await sb.from("whatsapp_programadas").insert(row);
    if (error) throw new Recusa(/duplicate|unique/i.test(error.message) ? "Esta mensagem já está no envio automático." : "O banco não guardou: " + error.message);
    await espelho(row, {}, hi);
    return { ok: true, prog: row, doc: camposDoc(row), hist: hi, conexao: await situacaoConexaoDe(remetente, loja) };
  }
  const row = await lerProg(id);
  if (!row || row.loja !== loja) throw new Recusa("Mensagem não encontrada no envio automático.");
  if (!podeMexerProg(p, row)) throw new Recusa("Só quem programou, quem vai enviar e o Administrador mexem nesta mensagem.");
  const perm = PROG_OPS[op];
  if (!perm) throw new Recusa("Pedido desconhecido.");
  if (perm.indexOf(row.situacao) < 0) throw new Recusa(recusaSituacao(row.situacao), { situacao: row.situacao, prog: row });
  if (op === "auto" && (row.situacao === "programada" || row.situacao === "tentando") && b.ligar === true && row.automatico)
    return { ok: true, prog: row, doc: camposDoc(row), hist: [] };
  /* a resposta de cada ação: a linha nova e o que entra na atividade (a tela aplica igual ao servidor) */
  const fim = async (n: any, extra: Record<string, unknown>, hi: any[]) => {
    if (!n) {
      const a = await lerProg(id);
      throw new Recusa(a && perm.indexOf(a.situacao) < 0 ? recusaSituacao(a.situacao) : "A mensagem mudou agora mesmo. Abra de novo e confira.",
        { situacao: a && a.situacao, prog: a });
    }
    await espelho(n, extra, hi);
    return { ok: true, prog: n, doc: { ...camposDoc(n), ...extra }, hist: hi };
  };
  if (op === "editar" || op === "reprogramar") {
    const d = dadosHora(b);
    if (d.ms < agoraMs - 60e3) throw new Recusa("O dia e a hora não podem ficar no passado.");
    const texto = op === "editar" ? String(b.texto ?? row.texto).trim() : row.texto;
    if (!texto) throw new Recusa("Escreva a mensagem.");
    const remetente = op === "editar" ? String(b.remetente || row.remetente) : row.remetente;
    if (remetente !== row.remetente || row.situacao === "precisa") await remetenteValido(remetente, loja);
    const f = await feriadosZap(loja), ef = horaEfetiva(d.ms, f);
    const partes: string[] = [];
    const antesQ = Date.parse(row.quando);
    if (texto !== row.texto) partes.push("texto antes: «" + cortaTxt(row.texto, 500) + "» · depois: «" + cortaTxt(texto, 500) + "»");
    if (d.ms !== antesQ) partes.push("dia e hora: " + dataCurtaSP(antesQ) + " " + hmSP(antesQ) + " → " + dataCurtaSP(d.ms) + " " + hmSP(d.ms));
    if (remetente !== row.remetente) partes.push("quem envia: " + row.remetente + " → " + remetente);
    if (op === "editar" && !partes.length && row.situacao === "programada") return { ok: true, prog: row, doc: camposDoc(row), hist: [] };
    const hi = [h(p.nome, (op === "editar" ? "Editada por " + p.nome : "Reprogramada por " + p.nome + " para " + dataCurtaSP(d.ms) + " às " + hmSP(d.ms)) +
      (op === "editar" && partes.length ? ": " + partes.join(" · ") : "") +
      (row.situacao === "cancelada" ? " (estava cancelada)" : "") + ".", agoraMs)];
    if (ef > d.ms) hi.push(h(p.nome, "Fora do horário de envio (7h às 21h, sem domingo e feriado): sai em " + dataCurtaSP(ef) + " às " + hmSP(ef) + ".", agoraMs));
    const campos = { texto, remetente, quando: new Date(d.ms).toISOString(), envia_em: new Date(ef).toISOString(),
      aviso_em: new Date(horaDoAviso(ef, f)).toISOString(), aviso_dado_em: null, aviso_resultado: null, situacao: "programada",
      tentativas: 0, primeira_falha_em: null, proxima_em: null, motivo: null, para_adm: false, programada_em: ag };
    const extra: Record<string, unknown> = { zapMsg: texto, obs: "Mensagem programada para o WhatsApp:\n" + texto, data: d.data,
      inicio: d.hora, colaborador: remetente, status: "", finalizado: false };
    return await fim(await mudarProg(row, campos, perm, hi), extra, hi);
  }
  if (op === "auto") {
    const ligar = b.ligar === true;
    const hi = [h(p.nome, ligar ? "Envio automático ligado por " + p.nome + "." : "Envio automático desligado por " + p.nome + ": sai com 1 clique na hora.", agoraMs)];
    const campos: Record<string, unknown> = { automatico: ligar, situacao: "programada", proxima_em: null, tentativas: 0, primeira_falha_em: null, motivo: null };
    if (ligar) campos.programada_em = ag;
    return await fim(await mudarProg(row, campos, perm, hi), {}, hi);
  }
  if (op === "cancelar") {
    const hi = [h(p.nome, "Cancelada por " + p.nome + ".", agoraMs)];
    return await fim(await mudarProg(row, { situacao: "cancelada", motivo: null, para_adm: false }, perm, hi), { status: "cancelada" }, hi);
  }
  if (op === "excluir") {
    const hi = [h(p.nome, "Excluída por " + p.nome + " (texto guardado: «" + cortaTxt(row.texto, 500) + "»).", agoraMs)];
    return await fim(await mudarProg(row, { situacao: "excluida", excluida_por: p.nome, excluida_em: ag, para_adm: false }, perm, hi),
      { status: "cancelada", zapPrgExcluida: { por: p.nome, em: carimboSP(agoraMs), texto: row.texto } }, hi);
  }
  if (op === "enviar_agora") {
    if (!p.pode) throw new Recusa("O seu WhatsApp do sistema foi bloqueado pelo Administrador.", { bloqueado: true });
    const r = await pegarProg(row, p.nome, perm);
    if (!r) { const a = await lerProg(id); throw new Recusa(a && perm.indexOf(a.situacao) < 0 ? recusaSituacao(a.situacao) : "A mensagem mudou agora mesmo. Abra de novo e confira.", { situacao: a && a.situacao, prog: a }); }
    let res: any;
    try { res = await enviarProgramada(r, p, false, agoraMs); }
    catch (e) {
      res = e instanceof ForaDoAr ? { fim: "tentando", fora: true, motivo: FORA_DO_AR } : { fim: "voltar", motivo: String((e as Error).message || e) };
    }
    /* do "Enviar agora", só a recusa de número/cadastro vira "precisa"; o resto volta como estava */
    if (res.fim === "precisa" && !(res.semDDD || res.fixo || res.invalido || res.foraDoCadastro || res.semWhatsapp)) res = { ...res, fim: "voltar" };
    const n = await fecharEnvio(r, res, false, p.nome, agoraMs);
    if (res.fim === "enviada") {
      const esp = n && (n as any).__espelho;
      return { ok: true, enviada: true, prog: n, numero: res.numero, envioId: res.envioId,
        doc: n ? { ...camposDoc(n), ...(esp ? esp.extra : {}) } : null, hist: esp ? esp.hi : [] };
    }
    const extra: Record<string, unknown> = {};
    ["conectar", "fora", "travada", "limite", "espera", "semDDD", "fixo", "invalido", "foraDoCadastro", "semWhatsapp", "liberaEm", "enviadasHora"]
      .forEach((k) => { if (res[k] !== undefined) extra[k] = res[k]; });
    const motivo = res.conectar ? "Seu WhatsApp não está conectado ao sistema." : res.travada ? TRAVADA_TXT : res.fora ? FORA_DO_AR
      : res.limite ? "Você chegou ao limite de " + POR_HORA + " mensagens nesta hora." : res.espera ? "Espere " + res.espera + " segundos entre um envio e outro."
      : res.motivo;
    throw new Recusa(motivo, { ...extra, prog: n || (await lerProg(id)) });
  }
  throw new Recusa("Pedido desconhecido.");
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
    /* 28/12 (mensagem programada): só a HORA da última mensagem recebida deste número nesta conexão —
       nada do texto. Serve à regra "o cliente mandou mensagem depois que ela foi programada". */
    try {
      const tsR = Number(x.messageTimestamp) ? new Date(Number(x.messageTimestamp) * 1000).toISOString() : new Date().toISOString();
      const { data: ja } = await sb.from("whatsapp_recebidas").select("ultima_em").eq("user_id", con.user_id).eq("numero", numero).maybeSingle();
      if (!ja || Date.parse(ja.ultima_em) < Date.parse(tsR))
        await sb.from("whatsapp_recebidas").upsert({ user_id: con.user_id, numero, ultima_em: tsR });
    } catch (eR) { console.error("recebida", String((eR as Error).message || eR)); }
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
    /* 28/12: o robô das mensagens programadas (o banco chama de minuto em minuto, só quando há o que fazer) */
    if (b.acao === "programadas_rodar") {
      const c = await cfg();
      if (!c.segredo || req.headers.get("x-segredo") !== c.segredo) return resp({ erro: "recusado" }, 403);
      return resp(await rodarProgramadas());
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
        if (estaTravada(c)) {
          /* 09/12: CONECTAR DE NOVO numa conexão travada — apaga a instância DESTA pessoa e cria limpa.
             A marca "travada" só sai depois que a nova nasceu; se algo falhar no meio, o próximo
             "Conectar" refaz (apagar o que já não existe conta como apagado). */
          if (!instanciaDaPessoa(c)) throw new Recusa("Não deu para refazer a sua conexão. Chame o Administrador.");
          /* 2º ajuste: logout antes, ~2 s, uma tentativa de apagar; recusada → continua travada e a
             pessoa recebe o passo a passo do celular (nada de repetir o apagar) */
          try { await apagarDepoisDoLogout(inst); }
          catch (eA) {
            if (eA instanceof ApagarRecusado) throw new Recusa(PRECISA_CELULAR_TXT, { travada: true, precisaCelular: true });
            throw eA;
          }
          try { await PROVEDOR.criar(inst); }
          catch (eC) {
            if (eC instanceof ForaDoAr) throw eC;
            await new Promise((r) => setTimeout(r, 2000));   /* a Evolution às vezes ainda segura o nome por um instante */
            await PROVEDOR.criar(inst);
          }
          await atualizarConexao(p.user_id, { situacao: "aguardando", motivo: null, avisos_versao: AVISOS_VERSAO, aviso_visto: true });
          c = await minhaConexao(p.user_id);
        } else if (!(await PROVEDOR.existe(inst))) {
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
          /* 09/12: o logout com erro não passa mais calado — apaga a instância da própria pessoa; a travada
             vai para apagar (2º ajuste: com o logout antes, ~2 s) */
          const como = estaTravada(c) ? await apagarComoFicou(c) : await sairOuApagar(c);
          /* não saiu nem deu para apagar: fica marcada travada (o "Conectar" apaga e cria de novo, e o "open"
             da Evolution não a devolve a conectado); senão, desconectado por você */
          const motivo = como === "erro" || como === "recusada" ? MOTIVO_TRAVADA
            : "desconectado por você" + (como === "apagada" ? " (conexão apagada: o WhatsApp não desconectava)" : "");
          await atualizarConexao(p.user_id, { situacao: "desconectado", desconectado_em: new Date().toISOString(),
            motivo, aviso_visto: true });
          if (como === "recusada") return resp({ ok: false, travada: true, precisaCelular: true, motivo: PRECISA_CELULAR_TXT });
        }
        return resp({ ok: true });
      }
      case "visto": {
        await atualizarConexao(p.user_id, { aviso_visto: true });
        return resp({ ok: true });
      }
      case "enviar":
        return resp(await enviar(p, b));
      /* 28/12: mensagem programada — criar, editar, reprogramar, ligar/desligar o automático, cancelar,
         excluir, enviar agora, a lista da empresa e a conexão de quem vai enviar */
      case "programada":
        return resp(await acaoProgramada(p, b));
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
        const precisam: string[] = [];
        for (const c of L || []) {
          const { data: dono } = await sb.from("perfis").select("loja,ambas").eq("user_id", c.user_id).maybeSingle();
          if (c.loja !== loja && !(dono && dono.ambas === true)) continue;
          /* 09/12: logout com erro → apaga a instância desta conexão (da empresa dele, conferida acima e
             pelo formato do nome); a travada vai para apagar (2º ajuste: com o logout antes, ~2 s) */
          const como = estaTravada(c) ? await apagarComoFicou(c) : await sairOuApagar(c);
          await atualizarConexao(c.user_id, { situacao: "desconectado", desconectado_em: new Date().toISOString(),
            motivo: como === "erro" || como === "recusada" ? MOTIVO_TRAVADA
              : "desligado pelo Administrador" + (como === "apagada" ? " (conexão apagada: o WhatsApp não desconectava)" : ""),
            aviso_visto: true });
          if (como === "recusada") precisam.push(String(c.nome || ""));
        }
        /* 2º ajuste: a Evolution recusou apagar — fica travada e o Administrador pede à pessoa que solte pelo celular */
        if (precisam.length) return resp({ ok: false, travada: true, precisaCelular: true,
          motivo: precisam.map((n) => "Não deu para desligar a conexão de " + n + ". Peça para ele(a) desconectar o aparelho do sistema " +
            "no celular (WhatsApp → Aparelhos conectados → Desconectar).").join(" ") });
        return resp({ ok: true });
      }
    }
    throw new Recusa("Pedido desconhecido.");
  } catch (e) {
    if (e instanceof Recusa) return resp({ ok: false, motivo: e.message, ...e.extra });
    if (e instanceof ForaDoAr) {
      console.error("whatsapp fora do ar", e.message);
      await anotarFora(loja, p, e.message);
      if (e instanceof Travada) return resp({ ok: false, fora: true, travada: true, motivo: TRAVADA_TXT });
      return resp({ ok: false, fora: true, motivo: FORA_DO_AR });
    }
    console.error("whatsapp", e);
    return resp({ ok: false, motivo: "O WhatsApp do sistema não respondeu: " + String((e as Error).message || e) });
  }
});
