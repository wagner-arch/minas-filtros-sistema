/* ==========================================================================
   ERP Minas Filtros — adapter Supabase
   Imita a superfície do banco do artifact (claude.use("db")) sobre a tabela
   única public.docs(colecao, id, loja, data jsonb, criado_em, atualizado_em).
   O HTML continua chamando col("clientes").limit(500).get(), grava(), etc.

   BIBLIOTECA (verificada em 09/09/2026: HTTP 200, 218 KB, define "var supabase")
   cdnjs NÃO publica o supabase-js — use o jsDelivr abaixo, com a versão fixa:

   <script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.116.0/dist/umd/supabase.js"></script>
   <script src="supabase/adapter.js"></script>

   COMO USAR (3 linhas — nesta ordem, as duas tags acima ANTES do <script> do sistema):
   1) var db = window.criarDbSupabase("https://SEUPROJETO.supabase.co", "SUA_CHAVE_ANON_PUBLICA");
   2) await db.auth.entrar(email, senha);  var p = await db.perfil();  // p.nome, p.funcao, p.loja
   3) db.lojaPadrao = p.loja;  await carregar();  render();  ouvirPedidos();

   SEGREDO: só a chave "anon public" entra aqui (ela é pública por natureza e vem
   protegida pela RLS). A service_role NUNCA — o adapter recusa e lança erro.

   O QUE ESTE ARQUIVO ENTREGA
   - db.collection(n).limit(N).get()   -> {docs:[{id,exists,data()}], size, empty, forEach, total}
   - db.collection(n).doc(id).set/get/delete
   - db.collection(n).onSnapshot(cb)   -> Realtime; devolve unsubscribe (com reconexão)
   - db.doc("config/empresa").get()    -> {exists:<booleano>, data():<obj|undefined>}
   - db.doc("config/empresa").set(obj)
   - db.auth.entrar/sair/sessao/aoMudar/redefinirSenha
   - db.perfil()                        -> linha de public.perfis do usuário logado
     (traz jornada, ultimo_acesso e consentiu_facial_em — o cartão de ponto precisa)
   - db.perfis(somenteAtivos)           -> a equipe inteira, com jornada
   - db.perfilGravar(linha)             -> upsert em public.perfis (só Administrador passa na RLS)
   - db.registrarAcesso()               -> RPC registrar_acesso (carimba ultimo_acesso)
   - db.registrarConsentimentoFacial()  -> RPC do aceite LGPD (art. 11)
   - db.proximoNumero(loja, tipo)       -> RPC atômica proximo_numero (fim das colisões)
   - EXTENSÕES: get({loja, de, ate}), contar(), exportar() — o HTML antigo ignora.

   DIFERENÇAS PROPOSITAIS EM RELAÇÃO AO BANCO ANTIGO (leia antes de integrar)
   a) TODA falha REJEITA a promise (rede, RLS, sessão expirada). O HTML de hoje
      engole o erro em grava()/apaga(); a correção fica no INTEGRACAO.md.
      O erro traz .ehRLS / .ehSessao / .ehRede e mensagem pronta para o toast.
      DOIS estados alimentam o banner, e eles são diferentes:
        db.online         -> rede/sessão. Volta sozinho quando o servidor responde.
        db.falhaPendente  -> a ÚLTIMA GRAVAÇÃO PERDIDA (inclusive erro de permissão).
                             NÃO some por causa de uma leitura que deu certo: só sai
                             quando a mesma gravação der certo ou o usuário chamar
                             db.reconhecerFalha(). É o banner persistente do item 4.
      db.aoEstado(ok, erro) é chamado nas viradas de (online && !falhaPendente).
   b) Toda leitura de coleção sai PAGINADA (o PostgREST corta em 1000 linhas por
      resposta): limit(2000) de pontos/movest chega inteiro em vez de cortado em 1000.
      ATENÇÃO — limite NÃO é o mesmo que "cabe tudo": quando a coleção tem mais
      documentos que o limite pedido, o adapter traz os MAIS NOVOS (ordena por id
      decrescente, que no id do sistema é ordem de criação) e devolve o array já
      em ordem crescente. O registro de hoje NUNCA fica de fora — quem fica é o
      mais antigo. E o corte é anunciado: snap.truncado + db.aoTruncar(colecao,
      total, trazidos). Sem limite, a leitura sai crescente e completa.
   c) get() devolve também q.total (total real no banco) para a tela poder dizer
      "mostrando 500 de 3.212".
   ========================================================================== */

(function () {
  "use strict";

  var VERSAO_ADAPTER = "1.0.0";
  var TABELA = "docs";
  var PAGINA = 1000; /* teto padrão de linhas por resposta do PostgREST */

  /* ======= FILA: no máximo TETO pedidos ao banco ao mesmo tempo (14/10) =======
     Com as páginas indo 6 a 6, duas coleções grandes lendo juntas (cadastros e aparelhos)
     mais os grupos passavam de 12 pedidos simultâneos. Medido no banco dele: cada coleção
     SOZINHA responde em 1 a 5 s, mas TODAS JUNTAS levavam 17 s — o servidor não fica mais
     rápido com mais pedidos ao mesmo tempo, fica mais lento, e ainda é ele que atende o
     resto da loja. A fila deixa o tempo previsível e não muda resposta nenhuma. */
  var TETO_SIMULTANEO = 6;
  var emVoo = 0, esperando = [];
  function puxarDaFila() {
    while (emVoo < TETO_SIMULTANEO && esperando.length) {
      var t = esperando.shift();
      emVoo++;
      (function (tarefa) {
        Promise.resolve().then(tarefa.fn).then(
          function (v) { emVoo--; puxarDaFila(); tarefa.ok(v); },
          function (e) { emVoo--; puxarDaFila(); tarefa.err(e); }
        );
      })(t);
    }
  }
  function naFila(fn) {
    /* v547: sessão derrubada = nada vai à rede. Sem isto o sistema repetia as leituras a cada
       poucos segundos e o banco devolvia dezenas de 401 por minuto. */
    if (SESSAO.invalida) return Promise.reject(erroDeSessao("sessão vencida", { code: "PGRST301" }));
    return new Promise(function (ok, err) { esperando.push({ fn: fn, ok: ok, err: err }); puxarDaFila(); });
  }
  /* quantas páginas de uma mesma coleção viajam juntas (06/10). 6 é o que o navegador abre
     por host em HTTP/1.1; acima disso elas só fariam fila do outro lado. */
  var PARALELO = 6;

  /* ------------------------------------------------------------------------
     MAPAS DO INVENTÁRIO
     campo do documento que vira a coluna docs.loja. null = coleção global
     (catálogo/cadastro compartilhado pelas 3 lojas) — grava loja NULL.
     ---------------------------------------------------------------------- */
  /* o id real da configuração no banco: a empresa original fica como está, as outras
     ganham o prefixo da loja. Vale SÓ para a coleção "config". */
  /* mensagens_zap: os textos do WhatsApp valem nas duas empresas (27/10).
     grupos_produtos, serie e preco: o CATÁLOGO É UM SÓ para as duas empresas (decisão dele,
     28/10 e 29/10) — os grupos, o número de série por grupo e o % do preço mínimo vão junto. */
  /* tipos de atendimento e de atividade (a mesma lista), motivos de finalização com os grupos,
     tipos e motivos desativados e o canal de cada tipo: IGUAIS nas duas empresas (04/11, pedido dele).
     Acrescentou numa, aparece na outra. */
  var CONFIG_GLOBAL = ["usuarios", "mensagens_zap", "grupos_produtos", "serie", "preco", "importacoes_catalogo",
    "tipos_atendimento", "motivos_finalizacao", "tipos_off", "motivos_off", "canais_tipo",
    "pedido_tela_antiga", "serie_regra"];   /* 27/11: a regra de série é do catálogo, que é um só */   /* 09/11 (v529): a chave de emergência da tela do pedido vale para as duas empresas */
  function configGlobal(colecao, id) {
    return colecao === "config" && CONFIG_GLOBAL.indexOf(String(id || "")) >= 0;
  }
  function idConfigReal(colecao, id, loja) {
    if (colecao !== "config" || !id) return id;
    if (configGlobal(colecao, id)) return id;   /* uma lista só para as duas empresas */
    var lj = loja || "mf";
    return lj === "mf" ? id : (lj + ":" + id);
  }
  /* o caminho de volta: o id que o sistema conhece, sem o prefixo da empresa */
  function idConfigVisivel(colecao, id) {
    if (colecao !== "config" || !id) return id;
    var i = String(id).indexOf(":");
    return i > 0 ? String(id).slice(i + 1) : id;
  }
  var CAMPO_LOJA = {
    clientes: "loja",
    /* v610 (25/11, regra dele): o EMPRÉSTIMO ENTRE EMPRESAS é o único registro que as duas
       empresas enxergam juntas — ele guarda a empresa de origem e a de destino dentro do
       próprio documento (de.loja / para.loja), então grava loja NULL, como os produtos.
       Fora dessa tela, Minas Filtros e WF continuam totalmente separadas. */
    emprestimos: null,
    /* CATÁLOGO ÚNICO (29/10): Minas Filtros e WF vendem os mesmos produtos, com os mesmos
       preços e códigos. Produto não tem empresa — grava loja NULL e vale para as duas.
       O ESTOQUE continua por empresa (movest, requisicoes e custodia são "loja"). */
    produtos: null,
    pedidos: "loja",
    orcamentos: "loja",
    atendimentos: "loja",
    fechamentos: "loja",
    ajustes: "loja",
    pontos: "loja",
    caixas: "loja",
    centros: "loja",
    fornecedores: "loja",
    titulos: "loja",
    movs: "loja",
    movest: "loja",
    requisicoes: "loja",
    equipamentos: "loja",
    ordens: "loja",
    notas: "loja",
    prestadores: "loja",
    servprest: "loja",
    remunprest: "loja",
    recibosprest: "loja",
    custodia: "loja",
    /* INVENTÁRIO (v465): o balanço é de cada empresa, como o estoque */
    inventarios: "loja",
    /* ENTRADA DE MERCADORIA (05/11): fornecedor, nota e custo; de cada empresa, como o estoque */
    entradas: "loja",
    /* NÚMERO DE SÉRIE (02/11): onde cada aparelho está, separado por empresa */
    series: "loja",
    /* FERRAMENTAS: eram globais desde a v388; em 23/10 passaram a ser de cada EMPRESA,
       junto com produtos, fornecedores, centros, prestadores e configurações. */
    ferramentas: "loja",
    /* cada empresa com as suas (23/10): o id leva o prefixo da loja, veja idConfigReal */
    config: "loja",
    rh: null,
    facial: null,
    ponto_fotos: "loja"
  };

  /* AS 18 COLEÇÕES DE DADOS DO DIA A DIA — é esta lista (branca, explícita) que
     o backup exporta. "config", "rh", "facial" e "ponto_fotos" ficam FORA de
     propósito: config/usuarios guarda CPF, salário, CTPS/PIS, filhos e a foto
     facial dos 7 colaboradores enquanto o documento antigo não for apagado. */
  var COLECOES_DADOS = [
    "clientes", "produtos", "pedidos", "orcamentos", "atendimentos",
    "fechamentos", "ajustes", "pontos", "caixas", "centros",
    "fornecedores", "titulos", "movs", "movest", "requisicoes",
    "equipamentos", "ordens", "notas", "entradas"
  ];

  /* documentos de config que o backup NUNCA leva (dado pessoal):
     usuarios   = cadastro antigo com hash de senha, CPF, salário e facial;
     celebracoes = aniversário/data de nascimento de todo mundo. */
  var CONFIG_NAO_EXPORTA = ["usuarios", "celebracoes"];

  /* nomes que alguém pode digitar por engano — o adapter recusa em vez de
     gravar num "primo" da coleção certa (o schema aceita os dois nomes nas
     policies só por segurança; aqui escolhemos UM, no singular). */
  var APELIDOS_PROIBIDOS = { pontos_fotos: "ponto_fotos" };

  /* coleções append-only: gravar é INSERT puro, nunca upsert. "ponto_fotos" é
     assim porque a RLS deixa o colaborador INSERIR a foto da própria batida e
     NÃO deixa atualizar (schema.sql, 8.3) — um upsert em id repetido cairia no
     ON CONFLICT DO UPDATE e levaria 42501, travando a marcação para sempre. */
  var COLECOES_SO_INSERIR = ["ponto_fotos"];

  /* coleções cujo "campo de data" é COMPETÊNCIA 'yyyy-mm' (e não 'yyyy-mm-dd').
     Comparar "2025-03" >= "2025-03-09" dá FALSO e some com o mês inteiro, então
     o filtro de período é truncado para 7 caracteres nessas coleções. */
  var COLECOES_COMPETENCIA = ["fechamentos", "ajustes"];

  /* campo de data usado nos filtros de período (extensão get({de,ate})).
     Compare sempre no MESMO formato do campo: 'yyyy-mm-dd', ou 'yyyy-mm'
     em fechamentos/ajustes (competência — ver COLECOES_COMPETENCIA). */
  var CAMPO_DATA = {
    clientes: "criadoEm",
    produtos: null,
    pedidos: "data",
    orcamentos: "data",
    atendimentos: "data",
    fechamentos: "comp",
    ajustes: "comp",
    pontos: "data",
    caixas: "dataSaldo",
    centros: null,
    fornecedores: "criadoEm",
    titulos: "vencimento",
    movs: "data",
    movest: "data",
    requisicoes: "data",
    equipamentos: "criadoEm",
    ordens: "abertura",
    notas: "emissao",
    entradas: "data",
    config: null,
    ponto_fotos: "data"
  };

  /* coleções com dado pessoal sensível — a RLS já barra, isto é só sinalização
     para quem for ler este arquivo, para o aviso no console e para o backup. */
  var COLECOES_RESTRITAS = ["rh", "facial", "ponto_fotos"];

  /* ------------------------------------------------------------------------
     UTILITÁRIOS
     ---------------------------------------------------------------------- */

  /* id novo quando o chamador não informa (set sem id / doc() sem argumento).
     Mesmo espírito do uid() do HTML: nunca colide na prática. */
  function novoId() {
    try {
      if (typeof crypto !== "undefined" && crypto && typeof crypto.randomUUID === "function") {
        return crypto.randomUUID();
      }
      if (typeof crypto !== "undefined" && crypto && typeof crypto.getRandomValues === "function") {
        var a = new Uint8Array(9), s = "", i;
        crypto.getRandomValues(a);
        for (i = 0; i < a.length; i++) s += a[i].toString(36);
        return Date.now().toString(36) + "-" + s.slice(0, 12);
      }
    } catch (e) { /* segue para o plano B */ }
    return Date.now().toString(36) + Math.random().toString(36).slice(2, 9);
  }

  function ehTexto(v) { return typeof v === "string" && v !== ""; }

  /* loja e nomes de campo/coleção entram em filtros montados à mão (.or, canal do
     Realtime, coluna data->>campo). Valide antes de concatenar. */
  function lojaSegura(v) {
    return ehTexto(v) && /^[A-Za-z0-9_-]{1,40}$/.test(v);
  }
  function nomeSeguro(v) {
    return ehTexto(v) && /^[A-Za-z0-9_]{1,60}$/.test(v);
  }

  /* Erro único do adapter: mensagem em português para a tela + tudo do original
     preservado em .codigo/.original para o console. NUNCA é engolido. */
  function ErroBanco(mensagem, contexto, original) {
    var e = new Error(mensagem);
    e.name = "ErroBanco";
    e.contexto = contexto || "";
    e.original = original || null;
    e.codigo = (original && (original.code || original.status)) || "";
    e.ehRLS = false;
    e.ehSessao = false;
    e.ehRede = false;
    return e;
  }

  /* ===================== SESSÃO VENCIDA (v547) =========================
     MEDIDO NO BANCO (Supabase, autenticação): num celular Android o sistema aberto
     (WebView/navegador) e o aplicativo que marca a localização em segundo plano usavam a MESMA
     sessão e renovavam o login quase ao mesmo tempo. O segundo pedido de renovação chegava com
     um refresh token que o primeiro já tinha gasto ("refresh_token_already_used / Possible
     abuse attempt"), o banco derrubava a sessão INTEIRA e todas as leituras passavam a voltar
     401 — e a tela ainda culpava a internet ("Não deu para conferir no banco…").
     Agora: (1) quem renova é só a página — `sessaoParaApp` não entrega mais o refresh token ao
     aplicativo; (2) numa aba só, uma renovação de cada vez (`SESSAO.renovando`); entre abas, o
     supabase-js 2.116 já usa a trava do navegador (Web Locks) no mesmo endereço; (3) reconhecida
     a sessão inválida, o adaptador PARA de ir à rede e avisa o sistema UMA VEZ, em vez de
     empilhar dezenas de 401 por minuto. */
  var SESSAO = { invalida: false, motivo: "", avisar: null, renovando: null };
  function ehErroDeSessao(erro) {
    var cod = String((erro && (erro.code || erro.status)) || "");
    var m = String((erro && (erro.message || erro.error_description || erro.error)) || erro || "").toLowerCase();
    if (cod === "PGRST301" || cod === "401" || cod === "refresh_token_already_used" ||
        cod === "refresh_token_not_found" || cod === "session_not_found") return true;
    return m.indexOf("refresh_token_already_used") >= 0 ||
           m.indexOf("already used") >= 0 ||
           m.indexOf("refresh token not found") >= 0 ||
           m.indexOf("invalid refresh token") >= 0 ||
           m.indexOf("session not found") >= 0 ||
           m.indexOf("session_not_found") >= 0 ||
           m.indexOf("jwt expired") >= 0 ||
           m.indexOf("jwt") >= 0 ||
           m.indexOf("not authenticated") >= 0;
  }
  function erroDeSessao(contexto, original) {
    var e = ErroBanco("Seu acesso expirou. Entre de novo para continuar.", contexto, original);
    e.ehSessao = true;
    return e;
  }
  function marcarSessaoInvalida(motivo) {
    if (SESSAO.invalida) return;
    SESSAO.invalida = true;
    SESSAO.motivo = String(motivo || "");
    try { console.warn("[sessão] acesso expirado: " + SESSAO.motivo); } catch (e) { }
    try { if (SESSAO.avisar) SESSAO.avisar(SESSAO.motivo); } catch (e) { }
  }
  function liberarSessao() { SESSAO.invalida = false; SESSAO.motivo = ""; SESSAO.renovando = null; }

  /* traduz o erro do PostgREST/GoTrue/fetch para algo que o usuário entenda */
  function traduzir(erro, contexto, ehEscrita) {
    var cod = String((erro && (erro.code || erro.status)) || "");
    var msg = String((erro && erro.message) || erro || "");
    var baixa = msg.toLowerCase();
    var e;

    if (cod === "42501" || baixa.indexOf("row-level security") >= 0 || baixa.indexOf("permission denied") >= 0) {
      e = ErroBanco("Sem permissão para " + (contexto || "esta operação") + ".", contexto, erro);
      e.ehRLS = true;
      return e;
    }
    /* v547: sessão vencida nunca mais se disfarça de falta de internet */
    if (ehErroDeSessao(erro)) {
      marcarSessaoInvalida(cod + " " + msg);
      return erroDeSessao(contexto, erro);
    }
    if (cod === "23505") {
      return ErroBanco("Registro duplicado em " + (contexto || "docs") + ".", contexto, erro);
    }
    if (baixa.indexOf("failed to fetch") >= 0 || baixa.indexOf("networkerror") >= 0 ||
        baixa.indexOf("load failed") >= 0 || baixa.indexOf("timeout") >= 0) {
      e = ErroBanco(ehEscrita
        ? "Sem conexão com o servidor — o registro NÃO foi salvo."
        : "Sem conexão com o servidor — não deu para ler os dados.", contexto, erro);
      e.ehRede = true;
      return e;
    }
    return ErroBanco("Falha no banco (" + (contexto || "docs") + "): " + msg, contexto, erro);
  }

  /* impede que alguém cole a service_role no HTML (ela ignora a RLS) */
  function conferirChave(chave) {
    if (!ehTexto(chave)) throw new Error("criarDbSupabase: informe a chave anon public do projeto.");
    try {
      var partes = chave.split(".");
      if (partes.length === 3) {
        var corpo = JSON.parse(atob(partes[1].replace(/-/g, "+").replace(/_/g, "/")));
        if (corpo && corpo.role === "service_role") {
          throw new Error(
            "criarDbSupabase: essa é a chave SERVICE_ROLE. Ela ignora a RLS e não pode " +
            "ficar num arquivo que o navegador baixa. Use a chave anon public."
          );
        }
      }
    } catch (e) {
      if (e && /SERVICE_ROLE/.test(e.message || "")) throw e; /* só o nosso erro sobe */
    }
    return chave;
  }

  function campoLojaDe(colecao) {
    return Object.prototype.hasOwnProperty.call(CAMPO_LOJA, colecao) ? CAMPO_LOJA[colecao] : "loja";
  }
  function campoDataDe(colecao) {
    return Object.prototype.hasOwnProperty.call(CAMPO_DATA, colecao) ? CAMPO_DATA[colecao] : null;
  }
  function ehCompetencia(colecao) { return COLECOES_COMPETENCIA.indexOf(colecao) >= 0; }
  function soInserir(colecao) { return COLECOES_SO_INSERIR.indexOf(colecao) >= 0; }

  /* recusa o apelido errado (pontos_fotos) antes que ele vire uma segunda
     coleção com metade das fotos e nenhum filtro de data. */
  function conferirNomeColecao(colecao) {
    if (Object.prototype.hasOwnProperty.call(APELIDOS_PROIBIDOS, colecao)) {
      throw ErroBanco(
        "Coleção \"" + colecao + "\" não existe neste sistema — use \"" +
        APELIDOS_PROIBIDOS[colecao] + "\".", colecao, null
      );
    }
    return colecao;
  }

  /* 'yyyy-mm-dd' -> 'yyyy-mm' nas coleções de competência (fechamentos/ajustes) */
  function ajustarLimiteData(colecao, valor) {
    if (!ehTexto(valor)) return valor;
    return ehCompetencia(colecao) ? valor.slice(0, 7) : valor;
  }

  /* ------------------------------------------------------------------------
     FORMATOS DE RETORNO (idênticos aos que o HTML já consome)
     ---------------------------------------------------------------------- */

  /* DocumentSnapshot: exists é PROPRIEDADE booleana (o HTML faz fp.exists&&...),
     data() devolve SEMPRE o mesmo objeto (é chamado 3x na mesma expressão) e
     undefined quando o documento não existe. */
  function fazerDocSnap(id, valor, existe) {
    var conteudo = existe ? (valor && typeof valor === "object" ? valor : {}) : undefined;
    return {
      id: id,
      exists: !!existe,
      data: function () { return conteudo; }
    };
  }

  /* QuerySnapshot: o HTML usa só .docs, mas devolvemos size/empty/forEach por
     compatibilidade, e .total (contagem real no banco) como extensão. */
  function fazerQuerySnap(linhas, total) {
    var docs = linhas.map(function (l) { return fazerDocSnap(l.id, l.data, true); });
    return {
      docs: docs,
      size: docs.length,
      empty: docs.length === 0,
      total: (typeof total === "number" ? total : docs.length),
      truncado: (typeof total === "number" && total > docs.length),
      forEach: function (fn, escopo) { docs.forEach(fn, escopo); }
    };
  }

  /* ------------------------------------------------------------------------
     FÁBRICA
     ---------------------------------------------------------------------- */

  var CACHE_CLIENTES = {}; /* evita 2 clientes GoTrue sobre o mesmo storage */

  function criarDbSupabase(url, chaveAnon, opcoes) {
    if (!window.supabase || typeof window.supabase.createClient !== "function") {
      throw new Error(
        "supabase-js não foi carregado. Ponha a tag <script src=\"https://cdn.jsdelivr.net/npm/" +
        "@supabase/supabase-js@2.116.0/dist/umd/supabase.js\"></script> ANTES de adapter.js."
      );
    }
    if (!ehTexto(url)) throw new Error("criarDbSupabase: informe a URL do projeto (https://xxxx.supabase.co).");
    conferirChave(chaveAnon);
    opcoes = opcoes || {};

    var chaveCache = url + "|" + chaveAnon;
    var sb = CACHE_CLIENTES[chaveCache];
    if (!sb) {
      sb = window.supabase.createClient(url, chaveAnon, {
        auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
        realtime: { params: { eventsPerSecond: 5 } }
      });
      CACHE_CLIENTES[chaveCache] = sb;
    }

    /* db.lojaPadrao é preenchido depois do login (perfil.loja). Serve de rede de
       segurança: documento de coleção com loja que chega sem o campo preenchido
       ainda vai para a loja certa. O gatilho no Postgres faz o mesmo no servidor. */
    var adapter = {
      versao: VERSAO_ADAPTER,
      sb: sb,
      lojaPadrao: opcoes.lojaPadrao || null,
      /* ---- estado, para o banner de falha (INTEGRACAO.md, item 4) --------
         online        = rede/sessão/permissão do servidor. Volta a true sozinho
                         assim que qualquer chamada é respondida.
         falhaPendente = a última GRAVAÇÃO que não entrou (rede, sessão, RLS).
                         NÃO é apagada por uma leitura que deu certo — senão o
                         banner sumiria em segundos por causa do Realtime e o
                         usuário acharia que o pedido foi salvo. Sai quando a
                         MESMA gravação der certo ou em db.reconhecerFalha().
         aoEstado(ok, erro) dispara nas viradas de (online && !falhaPendente). */
      online: true,
      ultimoErro: null,
      falhaPendente: null,
      aoEstado: typeof opcoes.aoEstado === "function" ? opcoes.aoEstado : null,
      /* chamado quando uma leitura com limite deixou documentos para trás:
         aoTruncar(colecao, total, trazidos) — a tela mostra "500 de 3.212". */
      aoTruncar: typeof opcoes.aoTruncar === "function" ? opcoes.aoTruncar : null,
      colecoes: Object.keys(CAMPO_LOJA),
      colecoesDados: COLECOES_DADOS.slice(),
      restritas: COLECOES_RESTRITAS.slice()
    };

    /* "tudo certo" = servidor respondendo E nenhuma gravação perdida em aberto */
    adapter.tudoOk = function () { return !!adapter.online && !adapter.falhaPendente; };

    var okAnterior = true;
    function avaliarEstado(e) {
      var ok = adapter.tudoOk();
      if (ok === okAnterior) return;
      okAnterior = ok;
      if (typeof adapter.aoEstado !== "function") return;
      var motivo = ok ? null : (e ||
        (adapter.falhaPendente && adapter.falhaPendente.erro) ||
        (adapter.ultimoErro && adapter.ultimoErro.erro) || null);
      try { adapter.aoEstado(ok, motivo); } catch (x) { console.warn("aoEstado", x); }
    }

    function definirOnline(ok, e) {
      adapter.online = !!ok;
      avaliarEstado(e);
    }
    /* registra o erro e devolve ele mesmo, para usar como `throw anotar(e)` */
    function anotar(e, ehEscrita) {
      adapter.ultimoErro = { quando: new Date().toISOString(), contexto: e.contexto || "", mensagem: e.message, erro: e };
      /* rede e sessão derrubam o estado do servidor. RLS não é queda de servidor, mas
         também não pode passar calada: vira falha pendente (banner aceso) — SÓ QUANDO
         É GRAVAÇÃO. O banner diz "o último registro NÃO foi gravado no banco", e numa
         LEITURA recusada isso é mentira que assusta: o vendedor lê que perdeu uma venda
         quando o que falhou foi ler o trajeto. Achado na validação ao vivo de 20/10. */
      if (e.ehRede || e.ehSessao) definirOnline(false, e);
      else if (e.ehRLS && ehEscrita) marcarFalha(e);
      return e;
    }
    /* gravação que não entrou: fica pendurada até dar certo ou ser reconhecida */
    function marcarFalha(e) {
      adapter.falhaPendente = {
        quando: new Date().toISOString(),
        contexto: e.contexto || "",
        mensagem: e.message,
        erro: e
      };
      avaliarEstado(e);
      return e;
    }
    /* a MESMA gravação deu certo (mesmo contexto: "gravar pedidos/abc") */
    function limparFalha(contexto) {
      adapter.ultimoErro = null;
      if (adapter.falhaPendente && adapter.falhaPendente.contexto === contexto) {
        adapter.falhaPendente = null;
      }
      avaliarEstado(null);
    }
    /* o usuário clicou em "entendi" no banner (ou refez o trabalho na mão) */
    adapter.reconhecerFalha = function () {
      adapter.falhaPendente = null;
      avaliarEstado(null);
      return true;
    };
    function estourar(e) { throw anotar(e); }

    /* toda resposta do supabase-js volta como {data,error}: aqui o error vira throw.
       NADA é engolido — é o contrário do grava()/apaga() de hoje.
       ehEscrita=true nas operações que MUDAM o banco: só elas acendem e apagam
       o banner persistente. Leitura que deu certo devolve o "online", nunca
       apaga uma gravação perdida. */
    /* ===== A SESSÃO VENCIDA DEIXOU DE PARECER FALTA DE PERMISSÃO (24/10) =====
       Relato dele: "não estou conseguindo alterar esse pedido", com a faixa dizendo
       "Sem permissão para gravar pedidos/…". Medido no banco: a recusa era
       "permission denied for table docs" — e só quem está AUTENTICADO tem esse direito
       (anon não tem nenhum). Ou seja: a aba estava aberta havia horas, a credencial
       venceu e as gravações passaram a ir sem sessão. A v364 já tratava isto nas Edge
       Functions; faltava nas gravações comuns.
       Aqui a sessão é renovada ANTES de gravar (custa nada quando ela está boa: o
       getSession é local e só renova faltando menos de 1 minuto) e, diante de uma recusa
       por permissão, há MAIS UMA tentativa com a credencial renovada — uma só, sem laço. */
    async function garantirSessao(margem) {
      if (!sb || !sb.auth) return null;
      try { return await adapter.auth.sessaoFresca(margem === undefined ? 60 : margem); }
      catch (e) { return null; }
    }
    function pareceSemSessao(erro) {
      var cod = String((erro && (erro.code || erro.status)) || "");
      var msg = String((erro && erro.message) || "").toLowerCase();
      return cod === "42501" || msg.indexOf("permission denied") >= 0 || ehErroDeSessao(erro);
    }
    /* executa; recusado por credencial, renova e tenta MAIS UMA vez */
    async function comSessao(tentar) {
      var r = await tentar();
      if (!(r && r.error && pareceSemSessao(r.error))) return r;
      var s = await garantirSessao(0);
      if (!s) {
        /* não há sessão nenhuma: o problema é esse, e não o perfil da pessoa */
        r.error = { code: "PGRST301", message: "sessão vencida (sem credencial)" };
        return r;
      }
      return await tentar();
    }
    /* v547: PORTÃO DA SESSÃO. Com a sessão derrubada, nenhuma consulta nasce — nem as que não
       passam pela fila (resumo, contagem, "só o que mudou"). Era isto que enchia o banco de 401. */
    function tab(nome) {
      if (SESSAO.invalida) throw erroDeSessao("ler " + nome, { code: "PGRST301" });
      return sb.from(nome);
    }
    function rpc(nome, args) {
      if (SESSAO.invalida) throw erroDeSessao(nome, { code: "PGRST301" });
      return sb.rpc(nome, args);
    }
    function conferir(resp, contexto, ehEscrita) {
      if (resp && resp.error) {
        var e = anotar(traduzir(resp.error, contexto, ehEscrita), ehEscrita);
        if (ehEscrita) marcarFalha(e);
        throw e;
      }
      definirOnline(true, null);
      if (ehEscrita) limparFalha(contexto);
      return resp;
    }

    /* -------------------- monta o SELECT de uma coleção --------------------
       crescente=false traz os documentos MAIS NOVOS primeiro (usado quando há
       limite, para o corte deixar de fora o antigo e não o de hoje). */
    /* CADA UM LÊ SÓ A EMPRESA EM QUE ENTROU (29/10). A regra do banco deixa quem tem a marca
       "ambas" (o Administrador das duas empresas) ler TUDO — e o sistema pedia tudo, porque a
       leitura não dizia de qual empresa. As telas escondiam a outra empresa, mas as rotinas da
       entrada não: em 27/10, entrando na WF, as arrumações rodaram em cima do catálogo e dos
       centros de custo da Minas Filtros (apagaram, regravaram e marcaram produtos como WF).
       Agora, numa coleção de empresa, a leitura pede a empresa aberta MAIS o que é das duas
       (loja nula). Quem pede outra empresa de propósito continua passando filtros.loja.
       Medido no banco como Wagner, com a regra de acesso valendo: 34 ms contra 118 sem filtro. */
    function filtrosDaEmpresa(colecao, filtros) {
      var f = {};
      Object.keys(filtros || {}).forEach(function (k) { f[k] = filtros[k]; });
      if (!ehTexto(f.loja) && campoLojaDe(colecao) && ehTexto(adapter.lojaPadrao)) {
        f.loja = adapter.lojaPadrao;
        f.lojaEstrita = false;
      }
      return f;
    }
    function daEmpresaAberta(colecao, loja) {
      if (!campoLojaDe(colecao) || !ehTexto(adapter.lojaPadrao)) return true;
      return loja === null || loja === undefined || loja === "" || loja === adapter.lojaPadrao;
    }
    function montarConsulta(colecao, filtros, contar, crescente, corte, soId) {
      /* soId: traz SÓ o código, sem o documento. É uma leitura muito leve (o índice já tem o
         código, o Postgres nem toca nas linhas) e é com ela que se acham os pontos de corte
         para pedir as páginas em paralelo. */
      filtros = filtros || {};
      /* de onde ler: a tabela de sempre, ou a leitura sem anexos da entrada (14/10).
         Lista fechada de propósito — nome de tabela não se monta com texto de fora. */
      var fonte = (filtros.fonte === "docs_sem_anexo") ? "docs_sem_anexo" : TABELA;
      var q = tab(fonte).select(soId ? "id" : "id,data", contar ? { count: "exact" } : undefined).eq("colecao", colecao);

      /* PAGINAÇÃO POR FAIXA DE CÓDIGO: a página seguinte começa logo depois do último
         código lido. Entra aqui, antes do order(), porque depois do order() o construtor
         do supabase-js não aceita mais filtro nenhum. */
      if (ehTexto(corte)) q = (crescente !== false) ? q.gt("id", corte) : q.lt("id", corte);

      /* SO O QUE MUDOU DESDE X (v349): o carimbo atualizado_em e do SERVIDOR — a trigger
         docs_antes_de_gravar o escreve em todo insert e update, nunca o navegador. E com
         ele que a entrada seguinte baixa so a diferenca em vez dos 24 MB de cadastros.
         Medido no banco dele: achar o que mudou entre 22.339 clientes custa 11 ms. */
      if (ehTexto(filtros.desde)) q = q.gt("atualizado_em", filtros.desde);

      if (ehTexto(filtros.loja)) {
        if (!lojaSegura(filtros.loja)) estourar(ErroBanco("Loja inválida no filtro: " + filtros.loja, colecao, null));
        if (filtros.lojaEstrita) {
          q = q.eq("loja", filtros.loja);
        } else {
          /* espelha o daLoja() do HTML: a loja atual MAIS os documentos globais */
          q = q.or("loja.eq." + filtros.loja + ",loja.is.null");
        }
      }

      var pediuPeriodo = ehTexto(filtros.de) || ehTexto(filtros.ate);
      var campoData = ehTexto(filtros.campoData) ? filtros.campoData : campoDataDe(colecao);
      /* o nome do campo entra na URL como coluna (data->>x): só letras e números */
      if (campoData && !nomeSeguro(campoData)) {
        estourar(ErroBanco("Campo de data inválido: " + campoData, colecao, null));
      }
      /* pedir período numa coleção sem campo de data mapeado NÃO pode devolver a
         coleção inteira em silêncio (era assim que um get({de:hoje,ate:hoje}) em
         ponto_fotos trazia todas as fotos JPEG já batidas). Estoura. */
      if (pediuPeriodo && !campoData) {
        estourar(ErroBanco(
          "A coleção \"" + colecao + "\" não tem campo de data mapeado: o filtro de " +
          "período seria ignorado. Informe {campoData:\"...\"} ou tire de/ate.", colecao, null
        ));
      }
      if (campoData && pediuPeriodo) {
        /* comparação de TEXTO em ISO. Os dois lados precisam estar no MESMO
           formato: 'yyyy-mm-dd' na maioria e 'yyyy-mm' na competência de
           fechamentos/ajustes ("2025-03" >= "2025-03-09" é FALSO e apagaria o
           mês inteiro). ajustarLimiteData() trunca quando é competência.
           Documento SEM o campo fica de fora do período — de propósito. */
        var de = ajustarLimiteData(colecao, filtros.de);
        var ate = ajustarLimiteData(colecao, filtros.ate);
        if (ehTexto(de)) q = q.gte("data->>" + campoData, de);
        if (ehTexto(ate)) q = q.lte("data->>" + campoData, ate);
      }

      /* ordem fixa: sem ela o .range() da paginação pode repetir/pular linhas.
         (id é a 2ª coluna da chave primária, então sai do índice, de graça.)
         O id do sistema começa com Date.now().toString(36), então ordem de id é
         ordem de criação: decrescente = mais novos primeiro. */
      return q.order("id", { ascending: crescente !== false });
    }

    /* -------------------- lê a coleção inteira, paginando ------------------
       O PostgREST devolve no máximo ~1000 linhas por resposta; limit(2000) de
       pontos/movest e limit(1000) de titulos/movs vinham cortados. Aqui a
       primeira página traz o count exato e o laço busca o resto por .range().

       QUANDO HÁ LIMITE a leitura é feita do MAIS NOVO para o mais antigo e o
       resultado é invertido no fim. Motivo: o id nasce de Date.now(), então
       ordenar por id crescente é ordenar do mais antigo para o mais novo — com
       limit(500) numa coleção de 3.000 documentos, a venda de hoje não voltava
       no F5 seguinte e sumia do Contas a Receber, da comissão e da agenda.
       Com o limite atingido e ainda havendo documentos, avisa por aoTruncar(). */
    async function buscarColecao(colecao, limite, filtros) {
      filtros = filtrosDaEmpresa(colecao, filtros);
      var alvo = (typeof limite === "number" && limite > 0) ? limite : Infinity;
      var crescente = !isFinite(alvo);  /* sem limite: crescente e completo */
      var linhas = [], total = null, guarda = 0, parouPorFalha = null;
      var aoAndar = (filtros && typeof filtros.aoAndar === "function") ? filtros.aoAndar : null;

      /* CADA PÁGINA COMEÇA DEPOIS DO ÚLTIMO CÓDIGO LIDO — não "pulando N linhas" (13/10).
         Medido no banco dele: a última das 23 páginas de cadastros levava 2.504 ms, porque
         "pular 21.000" obriga o Postgres a varrer essas 21.000 linhas e jogá-las fora. As 23
         páginas somadas faziam o banco varrer 276 mil linhas para entregar 22 mil — perto de
         31 segundos SÓ DE BANCO, que é o minuto entre abrir Clientes e a lista aparecer.
         Pedindo "a partir do último código", a mesma página sai em ~2 ms: o índice docs_pk
         (colecao, id) leva direto ao ponto. Mesma ordem e mesmas linhas, porque a ordem é
         fixa por id e o id é único dentro da coleção.
         O preço é que as páginas voltam a vir uma depois da outra (a faixa seguinte depende
         do último código da anterior), e com isso sai o paralelo de 6 da v311 — 23 idas e
         voltas custam cerca de 1 segundo, contra os 31 que saíram. */
      /* REDE QUE ENGASGA NÃO PODE DERRUBAR A LISTA INTEIRA (13/10). Medido no computador
         dele, com o sistema no ar: os cadastros são 23 páginas em sequência e, em duas de
         três aberturas, UMA delas voltou "Failed to fetch" — e a lista inteira ficava vazia,
         com a tela dizendo que o banco recusou a leitura. Numa leitura de 23 idas, e ainda
         mais no 4G do celular, uma falha solta é esperada, não é exceção.
         Agora cada página é tentada até 3 vezes, com espera crescente; erro que NÃO é de
         rede (permissão, sessão) não se repete, porque repetir não mudaria a resposta. */
      function esperarMs(ms) { return new Promise(function (ok) { setTimeout(ok, ms); }); }
      async function pagina(fn) {
        var ultimo = null;
        for (var t = 0; t < 3; t++) {
          if (t) await esperarMs(400 * t);
          /* passa pela fila: no máximo TETO_SIMULTANEO pedidos ao banco de uma vez */
          try { return conferir(await naFila(fn), "ler " + colecao); }
          catch (e) { ultimo = e; if (!e || !e.ehRede) break; }
        }
        throw ultimo;
      }

      var tam0 = Math.min(PAGINA, alvo);
      var r0 = await pagina(function () {
        return montarConsulta(colecao, filtros, true, crescente).limit(tam0);
      });
      var lote0 = r0.data || [];
      if (typeof r0.count === "number") total = r0.count;
      linhas = lote0.slice();

      var fim = (total !== null) ? Math.min(total, alvo) : alvo;
      if (aoAndar && linhas.length) {
        try { aoAndar(linhas.slice(), total === null ? linhas.length : total); }
        catch (e) { console.warn("aoAndar", e); }
      }

      /* ============ AS PÁGINAS QUE FALTAM VÃO 6 DE CADA VEZ (14/10) ==================
         A leitura por faixa da v331 matou o custo do "pular N linhas", mas deixou as páginas
         em FILA INDIANA: a faixa seguinte depende do último código da anterior. Nos 22.338
         cadastros dele isso são 24 idas uma esperando a outra — 35 s cronometrados.
         Agora os pontos de corte são descobertos ANTES, com uma leitura que traz SÓ O CÓDIGO
         (o Postgres responde pelo índice, sem tocar nas linhas: ~7 ms mesmo no fim da lista),
         e aí as páginas são pedidas em lotes de PARALELO. Cada página continua sendo uma
         faixa de código — nada depende de "pular registros".
         CONFERÊNCIA OBRIGATÓRIA no fim: o número de linhas tem de bater com o total e não
         pode haver código repetido. Não batendo, joga fora e lê em fila, do jeito seguro. */
      var faltam = fim - linhas.length;
      if (lote0.length >= tam0 && faltam > 0 && total !== null && faltam > PAGINA) {
        var juntas = await lerEmParalelo();
        if (juntas) {
          linhas = linhas.concat(juntas);
          if (aoAndar) {
            try { aoAndar(linhas.slice(), total); } catch (e) { console.warn("aoAndar", e); }
          }
        }
      }

      async function lerEmParalelo() {
        var nPag = Math.ceil(fim / PAGINA);                  /* páginas no total */
        if (nPag < 2 || nPag > 400) return null;
        /* o corte da página p é o código da linha p*PAGINA-1 (a última da página anterior).
           O da página 1 já está na mão: é o último do lote que acabou de chegar. */
        var offs = [];
        for (var p = 2; p < nPag; p++) offs.push(p * PAGINA - 1);
        var cortes;
        try {
          cortes = await Promise.all(offs.map(function (off) {
            return pagina(function () {
              return montarConsulta(colecao, filtros, false, crescente, null, true).range(off, off);
            }).then(function (r) {
              var d = (r && r.data) || [];
              return d.length ? d[0].id : null;
            });
          }));
        } catch (e) { return null; }              /* não deu: lê em fila, como antes */
        cortes.unshift(lote0[lote0.length - 1].id);
        if (cortes.some(function (c) { return !ehTexto(c); })) return null;

        var partes = new Array(cortes.length);
        for (var b = 0; b < cortes.length; b += PARALELO) {
          var bloco = [];
          for (var k = b; k < Math.min(b + PARALELO, cortes.length); k++) bloco.push(k);
          try {
            var lotes = await Promise.all(bloco.map(function (ix) {
              var tam = Math.min(PAGINA, fim - (ix + 1) * PAGINA);
              return pagina(function () {
                return montarConsulta(colecao, filtros, false, crescente, cortes[ix]).limit(tam);
              }).then(function (r) { return (r && r.data) || []; });
            }));
            for (var z = 0; z < bloco.length; z++) partes[bloco[z]] = lotes[z];
          } catch (e) { return null; }            /* qualquer falha: lê em fila, que sabe parar no meio */
        }
        var tudo = [];
        for (var i = 0; i < partes.length; i++) tudo = tudo.concat(partes[i] || []);
        /* a conferência: tem de fechar com o total e sem código repetido */
        var vistos = Object.create(null), repetido = false;
        linhas.concat(tudo).forEach(function (l) {
          if (vistos[l.id]) repetido = true; else vistos[l.id] = 1;
        });
        if (repetido || linhas.length + tudo.length !== fim) {
          console.warn("[adapter] " + colecao + ": leitura em paralelo não fechou (" +
            (linhas.length + tudo.length) + " de " + fim + (repetido ? ", com repetido" : "") +
            ") — lendo em fila.");
          return null;
        }
        return tudo;
      }

      while (lote0.length >= tam0 && linhas.length < fim) {
        var ultimo = linhas[linhas.length - 1];
        var corte = ultimo && ehTexto(ultimo.id) ? ultimo.id : null;
        if (!corte) break;                       /* sem código não há por onde continuar */
        var tam = Math.min(PAGINA, fim - linhas.length);
        var r;
        try {
          r = await pagina(function () {
            return montarConsulta(colecao, filtros, false, crescente, corte).limit(tam);
          });
        } catch (e) {
          /* três tentativas e nada: o que JÁ VEIO não se joga fora. A lista sai pelo caminho
             do truncamento, que acende "Lista incompleta: o sistema leu N de M" na faixa do
             topo (v325) — e as rotinas que criam registro já se recusam a decidir em cima de
             lista cortada. Perder as 22 páginas que chegaram por causa da 23ª seria pior.
             Sem NENHUMA linha, o erro sobe como sempre: aí não há lista para mostrar. */
          if (!linhas.length) throw e;
          console.warn("[adapter] " + colecao + ": a leitura parou em " + linhas.length +
            " de " + (total === null ? "?" : total) + " — " + ((e && e.message) || e));
          parouPorFalha = e;
          break;
        }
        var lote = r.data || [];
        if (!lote.length) break;
        linhas = linhas.concat(lote);
        /* a tela pode ir se enchendo enquanto o resto vem */
        if (aoAndar) {
          try { aoAndar(linhas.slice(), total === null ? linhas.length : total); }
          catch (e) { console.warn("aoAndar", e); }
        }
        if (lote.length < tam) break;            /* página incompleta: acabou a coleção */
        if (++guarda > 500) break;               /* trava anti-laço infinito */
      }

      /* veio do mais novo para o mais antigo: devolve na ordem de sempre */
      if (!crescente) linhas.reverse();

      var snap = fazerQuerySnap(linhas, total === null ? linhas.length : total);
      /* truncado pelo LIMITE da tela é de propósito; truncado porque a REDE caiu no meio é
         outra coisa, e é o que a tela de preparo precisa saber para não liberar o sistema */
      snap.parouPorFalha = parouPorFalha;
      if (snap.truncado && typeof adapter.aoTruncar === "function") {
        try { adapter.aoTruncar(colecao, snap.total, snap.size); }
        catch (e) { console.warn("aoTruncar", e); }
      }
      if (snap.truncado) {
        console.warn("[adapter] " + colecao + ": carregados os " + snap.size +
          " mais recentes de " + snap.total + " no banco (limite da tela).");
      }
      return snap;
    }

    async function buscarDoc(colecao, id) {
      var r = conferir(
        await tab(TABELA).select("data").eq("colecao", colecao).eq("id", id).maybeSingle(),
        "ler " + colecao + "/" + id
      );
      /* documento inexistente: exists=false e data()===undefined (o HTML testa isso) */
      if (!r.data) return fazerDocSnap(idConfigVisivel(colecao, id), undefined, false);
      return fazerDocSnap(idConfigVisivel(colecao, id), r.data.data, true);
    }

    /* TRAVA DA ASSINATURA DO PEDIDO (v674, 11/12, regra dele: "nenhuma gravação de pedido pode
       apagar ou desligar uma assinatura já aplicada"). A gravação do pedido é o documento INTEIRO,
       e uma tela aberta antes de o cliente assinar pelo link (ou com a memória ainda velha) segura
       uma cópia SEM a assinatura — salvar essa cópia apagava a assinatura no banco. Aqui, se a
       cópia não traz a imagem, a assinatura do banco (imagem, "assinado pelo link" e a marca)
       é devolvida antes de gravar. Com imagem, a marca "assinado" vai sempre ligada.
       Mesmo molde da trava dos anexos do cliente: fica no adapter para cobrir os ~50 pontos que
       gravam pedido e qualquer caminho novo. Não deu para ler: não se grava por cima.
       Hoje NÃO existe caminho que tire uma assinatura (pedido alterado depois de assinado mantém
       a assinatura e ganha "alteradaAposAssinatura"). Um caminho próprio, se um dia existir,
       grava junto o campo assinaturaRetirada = {por, quando, motivo} — e só ele passa por aqui. */
    async function protegerAssinaturaPedido(corpo, obj, idFinal) {
      if (corpo.assinaturaImg) { corpo.assinado = true; if (obj && typeof obj === "object") obj.assinado = true; return; }
      if (corpo.assinaturaRetirada) return;
      var atual = null, link = null;
      try {
        var snap = await buscarDoc("pedidos", idFinal);
        atual = (snap && snap.exists) ? snap.data() : null;
        /* o pedido do banco também está sem a imagem: o cliente pode ter assinado pelo link e
           a assinatura ainda não ter entrado (ou ter sido apagada por uma gravação no mesmo
           instante). A tabela dos links nunca é regravada pelo pedido: ela é a garantia. */
        if (!atual || !atual.assinaturaImg) {
          var rl = conferir(
            await comSessao(function () {
              return tab("assinaturas_link")
                .select("token,assinatura,assinante_nome,assinante_doc,assinado_em")
                .eq("pedido_id", idFinal).eq("status", "assinado")
                .order("assinado_em", { ascending: false }).limit(1);
            }),
            "conferir a assinatura do pedido " + idFinal,
            false
          );
          link = (rl.data && rl.data[0] && rl.data[0].assinatura) ? rl.data[0] : null;
        }
      } catch (e) {
        estourar(ErroBanco("Não deu para conferir a assinatura deste pedido antes de salvar. " +
          "Tente de novo.", "gravar pedidos/" + idFinal, e));
      }
      var volta;
      if (atual && atual.assinaturaImg) {
        volta = { assinaturaImg: atual.assinaturaImg, assinado: true };
        if (atual.assinaturaLink && !corpo.assinaturaLink) volta.assinaturaLink = atual.assinaturaLink;
        /* v684: quando e quem assinou voltam junto com a imagem */
        if (atual.assinadoEm && !corpo.assinadoEm) volta.assinadoEm = atual.assinadoEm;
        if (atual.assinadoPor && !corpo.assinadoPor) volta.assinadoPor = atual.assinadoPor;
        if (atual.alteradaAposAssinatura && !corpo.alteradaAposAssinatura) volta.alteradaAposAssinatura = atual.alteradaAposAssinatura;
      } else if (link) {
        volta = { assinaturaImg: link.assinatura, assinado: true,
          assinaturaLink: { quando: link.assinado_em, nome: link.assinante_nome || "", doc: link.assinante_doc || "", token: link.token },
          assinadoEm: link.assinado_em || new Date().toISOString(), assinadoPor: "link: " + (link.assinante_nome || "cliente") };
      } else if (atual && atual.assinado === true && corpo.assinado !== true) {
        /* v684: a MARCA também não se desliga (regra dele: "proteger a marca como a imagem").
           O pedido do banco está assinado sem a imagem (pedido antigo, ou só a marca): a cópia
           que chega com "assinado" desligado não passa por cima. */
        volta = { assinado: true };
        if (atual.assinadoEm && !corpo.assinadoEm) volta.assinadoEm = atual.assinadoEm;
        if (atual.assinadoPor && !corpo.assinadoPor) volta.assinadoPor = atual.assinadoPor;
        if (atual.assinaturaLink && !corpo.assinaturaLink) volta.assinaturaLink = atual.assinaturaLink;
      } else return;
      /* a tela velha mudou o VALOR de um pedido já assinado: a assinatura fica, e o pedido sai
         marcado para recoletar, como na edição normal (alteradaAposAssinatura) */
      if (atual && volta.assinaturaImg && !volta.alteradaAposAssinatura && !corpo.alteradaAposAssinatura &&
          Math.round((+atual.total || 0) * 100) !== Math.round((+corpo.total || 0) * 100)) {
        volta.alteradaAposAssinatura = { quando: new Date().toISOString(), por: "", de: +atual.total || 0,
          para: +corpo.total || 0, motivo: "valor mudado numa tela aberta antes da assinatura" };
      }
      Object.keys(volta).forEach(function (k) {
        corpo[k] = volta[k];
        /* a tela que salvou fica igual ao banco (senão a próxima gravação teria de ler de novo) */
        if (obj && typeof obj === "object") { try { obj[k] = volta[k]; } catch (e2) {} }
      });
      try { console.warn("pedido " + (corpo.numero || idFinal) + ": a cópia salva não tinha a assinatura — mantida a do banco"); } catch (e3) {}
    }

    /* -------------------- grava (upsert integral, sem merge) ---------------
       ops.upsert === false força INSERT puro (coleção append-only). As coleções
       de COLECOES_SO_INSERIR já são insert por padrão. */
    async function gravarDoc(colecao, id, obj, ops) {
      if (obj === null || typeof obj !== "object") {
        estourar(ErroBanco("set() precisa de um objeto em " + colecao + ".", colecao, null));
      }
      /* id é obrigatório: gravar com id inventado cria documento órfão, que
         nunca mais é achado por id e é regravado num id diferente na próxima vez.
         Quem quer id automático usa add(). */
      var idFinal = ehTexto(id) ? id : (ehTexto(obj.id) ? obj.id : null);
      if (!ehTexto(idFinal)) {
        estourar(ErroBanco("set() sem id em " + colecao + " — informe doc(id) ou use add().", colecao, null));
      }

      var corpo = {};
      Object.keys(obj).forEach(function (k) { if (obj[k] !== undefined) corpo[k] = obj[k]; });
      corpo.id = idFinal; /* o HTML sempre espera obj.id === id do documento */

      /* TRAVA DOS ANEXOS DO CADASTRO (14/10). Desde a entrada rápida, os cadastros são lidos
         SEM o campo "anexos" (são 10 MB em 2 clientes, e seguravam 10 s da entrada). Gravar
         um desses cadastros gravaria o documento inteiro SEM o campo — ou seja, apagaria os
         anexos do cliente sem ninguém pedir. Aqui, se o campo não veio, ele é buscado e
         devolvido antes de gravar.
         A trava fica no adapter de propósito: são 11 pontos no sistema que gravam cliente, e
         qualquer caminho novo passa por aqui. Campo PRESENTE e vazio (a pessoa apagou os
         anexos de verdade) não dispara nada — e nenhum campo é removido do banco. */
      if (colecao === "clientes" && !Object.prototype.hasOwnProperty.call(corpo, "anexos")) {
        try {
          var atual = await buscarDoc("clientes", idFinal);
          var anx = (atual && atual.exists && atual.data()) ? atual.data().anexos : null;
          if (anx !== undefined && anx !== null) corpo.anexos = anx;
        } catch (e) {
          /* não deu para conferir: não se grava por cima do que não se conseguiu ler */
          estourar(ErroBanco("Não deu para conferir os anexos deste cadastro antes de salvar. " +
            "Tente de novo.", "gravar clientes/" + idFinal, e));
        }
      }
      if (colecao === "pedidos") await protegerAssinaturaPedido(corpo, obj, idFinal);

      var campo = campoLojaDe(colecao);
      var loja = null;
      if (campo) loja = ehTexto(corpo[campo]) ? corpo[campo] : (ehTexto(adapter.lojaPadrao) ? adapter.lojaPadrao : null);
      if (configGlobal(colecao, idFinal)) loja = null;

      var linha = { colecao: colecao, id: idFinal, loja: loja, data: corpo };
      var contexto = "gravar " + colecao + "/" + idFinal;
      var apenasInserir = (ops && typeof ops.upsert === "boolean") ? !ops.upsert : soInserir(colecao);

      await garantirSessao();
      if (apenasInserir) {
        var r = await comSessao(function () { return tab(TABELA).insert(linha); });
        /* id repetido numa coleção append-only = o documento JÁ ESTÁ gravado.
           É o caso da foto de ponto reenviada porque o registro de "pontos"
           falhou: a foto certa já está no banco, então isto é sucesso, não erro.
           (Com upsert seria ON CONFLICT DO UPDATE e a RLS mataria a batida.) */
        if (r && r.error && String(r.error.code || "") === "23505") {
          limparFalha(contexto);
          return idFinal;
        }
        conferir(r, contexto, true);
        return idFinal;
      }

      conferir(
        await comSessao(function () { return tab(TABELA).upsert(linha, { onConflict: "colecao,id" }); }),
        contexto,
        true
      );
      return idFinal;
    }

    async function apagarDoc(colecao, id) {
      /* sem id não há o que apagar: um delete de id vazio resolveria em silêncio
         e a tela diria "apagado" sem ter apagado nada. */
      if (!ehTexto(id)) {
        estourar(ErroBanco("delete() sem id em " + colecao + ".", colecao, null));
      }
      /* apagar id que existe no banco ou não resolve igual (o HTML conta com isso) */
      conferir(
        await comSessao(function () { return tab(TABELA).delete().eq("colecao", colecao).eq("id", id); }),
        "apagar " + colecao + "/" + id,
        true
      );
    }

    /* -------------------- Realtime (onSnapshot) ---------------------------
       Assina postgres_changes em public.docs filtrado por colecao=eq.<nome> e,
       a cada evento, REFAZ o get() completo e chama o callback com a coleção
       inteira — que é exatamente o que ouvirPedidos() espera. Simples, e não
       depende de reconstruir estado a partir de deltas.
       Reconecta sozinho (backoff 1s→30s) e, ao reconectar, força um recarregamento
       porque eventos podem ter sido perdidos enquanto o socket estava caído. */
    var seqCanal = 0;

    function assinarColecao(colecao, cb, opcoesAssin) {
      /* o nome vai concatenado no filtro do canal ("colecao=eq.<nome>") */
      if (!nomeSeguro(colecao)) estourar(ErroBanco("Coleção inválida para Realtime: " + colecao, colecao, null));
      opcoesAssin = opcoesAssin || {};
      var aoFalhar = typeof opcoesAssin.aoFalhar === "function" ? opcoesAssin.aoFalhar : null;
      var filtros = opcoesAssin.filtros || null;
      var limite = typeof opcoesAssin.limite === "number" ? opcoesAssin.limite : null;

      var vivo = true, canal = null, timerRetry = null, espera = 1000;
      var buscando = false, refazer = false, timerJunta = null;
      /* trocando = estamos derrubando o canal velho de propósito. O
         removeChannel() dispara o callback do canal antigo com "CLOSED" e, sem
         esta trava, esse CLOSED agendaria um novo retry — o canal saudável que
         acabou de entrar seria derrubado 1s depois, para sempre, e cada
         reconexão refaria a leitura COMPLETA da coleção. */
      var trocando = false;

      /* uma entrada de NF dispara 50+ eventos seguidos; junta a rajada num get só */
      function agendarRecarga() {
        if (!vivo || timerJunta) return;
        timerJunta = setTimeout(function () { timerJunta = null; recarregar(); }, 150);
      }

      async function recarregar() {
        if (!vivo) return;
        if (buscando) { refazer = true; return; }   /* junta rajadas num get só */
        buscando = true;
        try {
          var snap = await buscarColecao(colecao, limite, filtros);
          if (vivo) { try { cb(snap); } catch (e) { console.warn("onSnapshot callback " + colecao, e); } }
        } catch (e) {
          anotar(e);
          if (aoFalhar) { try { aoFalhar(e); } catch (e2) { /* ignora */ } }
          else console.warn("onSnapshot " + colecao, e);
        } finally {
          buscando = false;
          if (refazer && vivo) { refazer = false; recarregar(); }
        }
      }

      function agendarRetry() {
        if (!vivo || timerRetry) return;
        timerRetry = setTimeout(function () {
          timerRetry = null;
          espera = Math.min(espera * 2, 30000);
          abrirCanal();
        }, espera);
      }

      function fecharCanal() {
        if (!canal) return;
        trocando = true;
        try { sb.removeChannel(canal); } catch (e) { /* ignora */ }
        canal = null;
        trocando = false;
      }

      function abrirCanal() {
        if (!vivo) return;
        fecharCanal();
        var meuCanal = sb.channel("docs:" + colecao + ":" + (++seqCanal));
        canal = meuCanal;
        meuCanal.on(
          "postgres_changes",
          { event: "*", schema: "public", table: TABELA, filter: "colecao=eq." + colecao },
          function () { if (meuCanal === canal) agendarRecarga(); }
        );
        meuCanal.subscribe(function (status, err) {
          /* callback de canal já substituído: ignora (senão o CLOSED do canal
             velho derruba o novo e a reconexão vira laço de 1 em 1 segundo) */
          if (!vivo || meuCanal !== canal) return;
          if (status === "SUBSCRIBED") {
            espera = 1000;
            recarregar(); /* estado atual na entrada e depois de cada reconexão */
          } else if (status === "CHANNEL_ERROR" || status === "TIMED_OUT") {
            if (err) anotar(traduzir(err, "realtime " + colecao));
            agendarRetry();
          } else if (status === "CLOSED") {
            /* fechamento nosso (troca de canal / cancelar) não pede retry */
            if (!trocando) agendarRetry();
          }
        });
      }

      /* voltou da aba dormindo / voltou a internet: o socket pode ter perdido eventos */
      function aoVoltar() { if (vivo && (!document.hidden)) agendarRecarga(); }
      window.addEventListener("online", aoVoltar);
      document.addEventListener("visibilitychange", aoVoltar);

      abrirCanal();

      /* devolve o unsubscribe (o HTML de hoje ignora — o INTEGRACAO.md manda
         guardar para cancelar no sairSistema e ao trocar de loja) */
      return function cancelar() {
        vivo = false;
        if (timerRetry) { clearTimeout(timerRetry); timerRetry = null; }
        if (timerJunta) { clearTimeout(timerJunta); timerJunta = null; }
        window.removeEventListener("online", aoVoltar);
        document.removeEventListener("visibilitychange", aoVoltar);
        fecharCanal();
      };
    }

    /* -------------------- referências (a superfície que o HTML usa) -------- */

    /* doc(id) SEM id (undefined, null ou "") vira uma referência VAZIA: dá para
       ler (devolve exists:false, como o Firestore devolve para id inexistente,
       e é isso que `col("facial").doc((usuarioPor(x)||{}).id||"")` espera), mas
       gravar ou apagar nela estoura. Antes o adapter inventava um id: o registro
       entrava no banco num id aleatório, nunca mais era achado, e a gravação
       seguinte criava OUTRO; e o delete "dava certo" sem apagar nada. */
    function refDoc(colecao, id) {
      var idRef = ehTexto(id) ? id : null;
      var vazia = idRef === null;
      /* REJEITA a promise (não estoura solto): quem chama está em `await ... catch` */
      function semId(acao) {
        return Promise.reject(anotar(ErroBanco(
          acao + "() sem id em " + colecao + " — o documento não tem identificador.",
          colecao, null
        )));
      }
      return {
        id: idRef || "",
        vazia: vazia,
        colecao: colecao,
        path: colecao + "/" + (idRef || ""),
        get: function () {
          if (vazia) return Promise.resolve(fazerDocSnap("", undefined, false));
          return buscarDoc(colecao, idConfigReal(colecao, idRef, adapter.lojaPadrao));
        },
        set: function (obj, ops) {
          if (vazia) return semId("set");
          return gravarDoc(colecao, idConfigReal(colecao, idRef, adapter.lojaPadrao), obj, ops);
        },
        delete: function () {
          if (vazia) return semId("delete");
          return apagarDoc(colecao, idConfigReal(colecao, idRef, adapter.lojaPadrao));
        },
        /* atalhos que o HTML não usa hoje, mas que evitam surpresa se alguém tentar */
        update: function (obj, ops) {
          if (vazia) return semId("update");
          return gravarDoc(colecao, idConfigReal(colecao, idRef, adapter.lojaPadrao), obj, ops);
        },
        onSnapshot: function () {
          throw ErroBanco("onSnapshot de documento não implementado — assine a coleção.", colecao, null);
        }
      };
    }

    function refColecao(colecao) {
      if (!ehTexto(colecao)) throw new Error("collection(): informe o nome da coleção.");
      conferirNomeColecao(colecao); /* recusa "pontos_fotos" (o certo é ponto_fotos) */

      function comLimite(n) {
        var limite = (typeof n === "number" && n > 0) ? Math.floor(n) : null;
        return {
          /* get() aceita os filtros opcionais {loja, de, ate, lojaEstrita, campoData} */
          get: function (filtros) { return buscarColecao(colecao, limite, filtros); },
          limit: function (m) { return comLimite(m); },
          onSnapshot: function (cb, seg) {
            return refColecao(colecao).onSnapshot(cb, seg, limite);
          }
        };
      }

      return {
        id: colecao,
        limit: comLimite,
        doc: function (id) { return refDoc(colecao, id); },
        get: function (filtros) { return buscarColecao(colecao, null, filtros); },
        /* onSnapshot(cb) — como no Firestore, o 2º argumento pode ser a função de
           erro OU um objeto {filtros, limite, aoFalhar}. */
        onSnapshot: function (cb, seg, limitePrevio) {
          if (typeof cb !== "function") throw new Error("onSnapshot(): informe a função de callback.");
          var op = {};
          if (typeof seg === "function") op.aoFalhar = seg;
          else if (seg && typeof seg === "object") op = seg;
          if (limitePrevio && op.limite == null) op.limite = limitePrevio;
          return assinarColecao(colecao, cb, op);
        },
        /* não implementados de propósito: o inventário confirma que o HTML não usa.
           Melhor um erro claro do que "undefined is not a function". */
        where: function () {
          throw ErroBanco("where() não existe neste adapter — use get({loja, de, ate}).", colecao, null);
        },
        orderBy: function () {
          throw ErroBanco("orderBy() não existe — a leitura já sai ordenada por id.", colecao, null);
        },
        /* add() é o ÚNICO lugar que inventa id (set()/delete() exigem um) */
        add: function (obj, ops) { return refDoc(colecao, novoId()).set(obj, ops); }
      };
    }

    /* db.doc("config/empresa") — o HTML só usa caminhos com uma barra.
       Aceita caminho mais fundo quebrando na ÚLTIMA barra. */
    function refCaminho(caminho) {
      if (!ehTexto(caminho)) throw new Error("doc(): informe o caminho, ex.: \"config/empresa\".");
      var corte = caminho.lastIndexOf("/");
      if (corte <= 0 || corte === caminho.length - 1) {
        throw new Error("doc(\"" + caminho + "\"): o caminho precisa ser \"colecao/id\".");
      }
      return refDoc(conferirNomeColecao(caminho.slice(0, corte)), caminho.slice(corte + 1));
    }

    /* -------------------- Auth ------------------------------------------- */
    adapter.auth = {
      /* rejeita com mensagem genérica: não dizemos se o e-mail existe */
      entrar: async function (email, senha) {
        liberarSessao();   /* v547: entrou de novo, o adaptador volta a falar com o banco */
        if (!ehTexto(email) || !ehTexto(senha)) {
          throw anotar(ErroBanco("Informe e-mail e senha.", "login", null));
        }
        var r = await sb.auth.signInWithPassword({ email: String(email).trim(), password: senha });
        if (r.error) {
          var baixa = String(r.error.message || "").toLowerCase();
          if (baixa.indexOf("invalid login") >= 0 || baixa.indexOf("invalid_credentials") >= 0) {
            throw anotar(ErroBanco("E-mail ou senha inválidos.", "login", r.error));
          }
          if (baixa.indexOf("email not confirmed") >= 0) {
            throw anotar(ErroBanco("E-mail ainda não confirmado — abra o convite que enviamos.", "login", r.error));
          }
          throw anotar(traduzir(r.error, "login"));
        }
        return r.data; /* {user, session} */
      },
      /* SAIR SÓ NESTE APARELHO (29/10). O padrão do supabase-js é "global": sair no computador
         derrubava também o aplicativo do celular e os outros computadores da mesma pessoa.
         Desconectar à distância (celular perdido) continua pela função criar-acesso. */
      sair: async function (escopo) {
        var r = await sb.auth.signOut({ scope: escopo === "global" ? "global" : "local" });
        if (r && r.error) throw anotar(traduzir(r.error, "sair"));
        return true;
      },
      sessao: async function () {
        var r = await sb.auth.getSession();
        if (r && r.error) throw anotar(traduzir(r.error, "sessão"));
        return (r && r.data && r.data.session) || null;
      },
      usuario: async function () {
        var s = await adapter.auth.sessao();
        return (s && s.user) || null;
      },
      /* SESSÃO FRESCA PARA QUEM PRECISA DO TOKEN NA MÃO (19/10, relato dele ao cadastrar o
         Erico: "Não deu certo: Sessão inválida ou expirada"). `getSession()` devolve o que
         está guardado SEM renovar: numa aba aberta há horas, o token já venceu, e as Edge
         Functions (que conferem o token por conta própria) recusam com 401. Aqui a sessão é
         renovada quando falta pouco para vencer — ou já venceu. */
      sessaoFresca: async function (margemSeg) {
        if (SESSAO.invalida) return null;
        var s = await adapter.auth.sessao();
        var margem = margemSeg || 120;
        var agora = Math.floor(Date.now() / 1000);
        if (s && s.expires_at && (s.expires_at - agora) > margem) return s;
        /* v547: UMA renovação de cada vez. Antes, as leituras em paralelo chamavam isto juntas e
           cada uma mandava o seu pedido de renovação — e o segundo já ia com o token gasto. */
        if (SESSAO.renovando) { try { return await SESSAO.renovando; } catch (e) { return null; } }
        SESSAO.renovando = (async function () {
          try {
            var r = await sb.auth.refreshSession();
            if (r && r.error) {
              if (ehErroDeSessao(r.error)) marcarSessaoInvalida("renovar: " + (r.error.message || ""));
              return s;
            }
            if (r && r.data && r.data.session) return r.data.session;
          } catch (e) {
            if (ehErroDeSessao(e)) marcarSessaoInvalida("renovar: " + (e && e.message));
          }
          return s;   /* não deu para renovar: vale o que há, e quem chamou trata a recusa */
        })();
        try { return await SESSAO.renovando; } finally { SESSAO.renovando = null; }
      },
      /* ---- v547: o sistema quer saber na hora que a sessão caiu ---- */
      aoVencer: function (cb) { SESSAO.avisar = (typeof cb === "function") ? cb : null; },
      vencida: function () { return !!SESSAO.invalida; },
      motivoVencida: function () { return SESSAO.motivo; },
      liberar: liberarSessao,
      /* só para o teste automático: finge a derrubada que o banco faz */
      fingirVencida: function (motivo) { marcarSessaoInvalida(motivo || "teste"); },
      /* devolve a função para cancelar a escuta */
      aoMudar: function (cb) {
        if (typeof cb !== "function") throw new Error("aoMudar(): informe a função de callback.");
        var r = sb.auth.onAuthStateChange(function (evento, sessao) {
          try { cb(evento, sessao); } catch (e) { console.warn("aoMudar", e); }
        });
        return function () {
          try { r.data.subscription.unsubscribe(); } catch (e) { /* ignora */ }
        };
      },
      /* substitui o botão "zerar senha" do cadastro de colaborador */
      redefinirSenha: async function (email, urlRetorno) {
        var op = ehTexto(urlRetorno) ? { redirectTo: urlRetorno } : undefined;
        var r = await sb.auth.resetPasswordForEmail(String(email || "").trim(), op);
        if (r && r.error) throw anotar(traduzir(r.error, "redefinir senha"));
        return true;
      },
      /* usado na tela que o próprio colaborador abre pelo link do e-mail */
      trocarSenha: async function (novaSenha) {
        var r = await sb.auth.updateUser({ password: novaSenha });
        if (r && r.error) throw anotar(traduzir(r.error, "trocar senha"));
        return true;
      }
    };

    /* -------------------- perfil (public.perfis) --------------------------
       O "nome" desta tabela é a MESMA string que o HTML usa em vendedor,
       colaborador, criadoPor, metas[nome] etc. Trocar o nome aqui renomeia a
       pessoa no sistema inteiro — cuidado. */
    adapter.perfil = async function (userId) {
      var id = userId;
      if (!ehTexto(id)) {
        var s = await adapter.auth.sessao();
        if (!s || !s.user) return null; /* sem sessão: sem perfil, sem erro */
        id = s.user.id;
      }
      /* jornada, ultimo_acesso e consentiu_facial_em PRECISAM vir:
         - jornada: sem ela o cartão de ponto usa a jornada padrão para todo
           mundo, calcula atraso/falta com o horário errado e erra o prêmio de
           assiduidade (dinheiro); quem tem bateponto:"nao" volta a ser cobrado.
         - consentiu_facial_em: sem ele o termo LGPD reaparece em TODA batida.
         - ultimo_acesso: a tela de usuários mostra "nunca acessou" sem ele. */
      var r = conferir(
        await tab("perfis")
          .select("user_id,nome,funcao,loja,ambas,ativo,jornada,ultimo_acesso,consentiu_facial_em,criado_em")
          .eq("user_id", id).maybeSingle(),
        "ler perfil"
      );
      return r.data || null;
    };

    /* toda a equipe (alimenta USUARIOS/EQUIPE no lugar de config/usuarios).
       jornada vai junto: é ela que o cartão de ponto usa em jornadaDe(nome). */
    adapter.perfis = async function (somenteAtivos) {
      /* `ambas` é a marca de quem entra nas DUAS empresas (26/10): sem ela o sistema
         não sabia que o Administrador pertence às duas e o tirava da lista da WF. */
      var q = tab("perfis").select("user_id,nome,funcao,loja,ambas,ativo,jornada").order("nome", { ascending: true });
      if (somenteAtivos !== false) q = q.eq("ativo", true);
      var r = conferir(await q, "ler perfis");
      return r.data || [];
    };

    /* -------------------- numeração atômica -------------------------------
       Fim do pedidos.filter(...).length+20801: o número sai de uma linha
       travada no Postgres, então dois vendedores nunca recebem o mesmo. */
    adapter.proximoNumero = async function (loja, tipo) {
      if (!ehTexto(loja) || !ehTexto(tipo)) {
        throw anotar(ErroBanco("proximoNumero(loja, tipo): os dois são obrigatórios.", "numeracao", null));
      }
      var r = conferir(
        await rpc("proximo_numero", { p_loja: loja, p_tipo: tipo }),
        "gerar número de " + tipo,
        true /* muda o banco: entra no controle do banner */
      );
      var n = (r && r.data !== null && r.data !== undefined) ? Number(r.data) : NaN;
      if (!isFinite(n)) throw anotar(ErroBanco("O banco não devolveu o próximo número de " + tipo + ".", "numeracao", null));
      return n;
    };

    /* TROCAR UM PRODUTO POR OUTRO E APAGAR O ANTIGO (03/11): tudo no banco, numa transação,
       nas duas empresas e nos registros que o aparelho não carregou (supabase/trocar-produto.sql).
       soContar = true só devolve quantos documentos citam o produto, sem mudar nada. */
    adapter.trocarProduto = async function (antigo, novo, soContar) {
      if (!ehTexto(antigo) || !ehTexto(novo)) {
        throw anotar(ErroBanco("trocarProduto(antigo, novo): os dois são obrigatórios.", "trocar o produto", null));
      }
      var r = conferir(
        await comSessao(function () {
          return rpc("trocar_produto", { p_antigo: antigo, p_novo: novo, p_so_contar: !!soContar });
        }),
        soContar ? "contar onde o produto aparece" : "trocar o produto",
        !soContar
      );
      return (r && r.data) || {};
    };

    /* ---------- PEGAR A REQUISIÇÃO NO ALMOXARIFADO (27/11) ----------------
       "Aceitar requisição" = "peguei". A conta do saldo e a gravação do
       movimento acontecem na MESMA transação do banco, com o produto
       travado, porque duas pessoas podem aceitar a última peça ao mesmo
       tempo e o almoxarifado nunca pode ficar negativo. O destino e o
       nome de quem pegou NÃO são passados daqui: o banco tira o destino
       da própria requisição e o nome do login. Ver
       supabase/requisicao-pegar.sql. */
    adapter.requisicaoPegar = async function (loja, reqId, itens, data, series) {
      if (!ehTexto(loja) || !ehTexto(reqId)) {
        throw anotar(ErroBanco("requisicaoPegar(loja, reqId): os dois são obrigatórios.", "pegar no almoxarifado", null));
      }
      var r = conferir(
        await comSessao(function () {
          return rpc("requisicao_pegar", {
            p_loja: loja, p_req_id: reqId,
            p_itens: itens || [], p_data: data || "", p_series: series || {} });
        }),
        "pegar no almoxarifado",
        true   /* muda o banco: entra no controle do banner de "não foi gravado" */
      );
      return (r && r.data) || {};
    };

    /* ---------- RECEBER A DEVOLUÇÃO NO ALMOXARIFADO (16/12, v697) --------
       O almoxarifado aceita a devolução: a quantidade e AS SÉRIES CONFERIDAS
       passam do estoque de quem devolveu para o almoxarifado na MESMA
       transação do banco. Sem a série de cada unidade de produto que
       controla série, a função não grava nada. Ver
       supabase/devolucao-serie.sql.
       >>> Enquanto essa função não estiver aplicada no banco, a chamada
       devolve { semFuncao: true } e o sistema segue pelo caminho da tela,
       sem banner de falha e sem susto para quem está recebendo. */
    adapter.devolucaoReceber = async function (loja, reqId, data, series) {
      if (!ehTexto(loja) || !ehTexto(reqId)) {
        throw anotar(ErroBanco("devolucaoReceber(loja, reqId): os dois são obrigatórios.", "receber a devolução", null));
      }
      var resp = await comSessao(function () {
        return rpc("devolucao_receber", {
          p_loja: loja, p_req_id: reqId,
          p_data: data || "", p_series: series || {} });
      });
      if (resp && resp.error) {
        var txt = String((resp.error.code || "") + " " + (resp.error.message || "") + " " + (resp.error.hint || ""));
        if (/PGRST202|42883|could not find the function|does not exist|not find the function/i.test(txt)) {
          return { semFuncao: true };
        }
      }
      var r = conferir(resp, "receber a devolução", true);
      return (r && r.data) || {};
    };

    /* o saldo FRESCO de um produto num estoque, e quanto dele está
       separado para encomenda. É com estes dois que a tela monta a
       pergunta "O almoxarifado tem X. Pegar X agora?" antes de pegar. */
    adapter.saldoFresco = async function (loja, produto, local) {
      var r = conferir(
        await comSessao(function () {
          return rpc("est_saldo", { p_loja: loja, p_produto: produto, p_local: local });
        }),
        "ler o saldo do almoxarifado",
        false
      );
      return Number((r && r.data) || 0);
    };
    adapter.reservadoEncomenda = async function (loja, produto, local) {
      var r = conferir(
        await comSessao(function () {
          return rpc("est_reservado_encomenda", { p_loja: loja, p_produto: produto, p_local: local });
        }),
        "ler o que está separado para encomenda",
        false
      );
      return Number((r && r.data) || 0);
    };

    /* -------------------- link de assinatura do cliente -------------------
       A venda fechada por telefone vira um link que o cliente abre, lê e
       assina (assinar.html). A tabela e as duas funções públicas estão em
       supabase/assinatura-link.sql — sem elas, estes métodos avisam. */
    adapter.criarLinkAssinatura = async function (dados) {
      var r = conferir(
        await tab("assinaturas_link").insert(dados).select("token,expira_em").single(),
        "criar o link de assinatura",
        false   /* a janela do link já explica a falha: não acende o banner de "não foi gravado" */
      );
      return r.data;
    };
    /* links de um pedido (ou de todos), mais recentes primeiro */
    adapter.linksAssinatura = async function (pedidoId) {
      var q = tab("assinaturas_link")
        .select("token,pedido_id,pedido_numero,cliente,status,criado_em,criado_por,expira_em,assinatura,assinante_nome,assinante_doc,assinado_em,aplicado_em")
        .order("criado_em", { ascending: false }).limit(300);
      if (ehTexto(pedidoId)) q = q.eq("pedido_id", pedidoId);
      var r = conferir(await q, "ler os links de assinatura", false);
      return r.data || [];
    };
    /* assinaturas que o cliente já fez e que ainda não entraram no pedido */
    adapter.assinaturasNovas = async function () {
      var r = conferir(
        await tab("assinaturas_link")
          .select("token,pedido_id,pedido_numero,assinatura,assinante_nome,assinante_doc,assinado_em")
          .eq("status", "assinado").is("aplicado_em", null).limit(200),
        "ler as assinaturas recebidas",
        false
      );
      return r.data || [];
    };
    adapter.marcarAssinaturaAplicada = async function (token) {
      conferir(
        await tab("assinaturas_link").update({ aplicado_em: new Date().toISOString() }).eq("token", token),
        "marcar a assinatura como recebida",
        true
      );
      return true;
    };
    adapter.cancelarLinkAssinatura = async function (token) {
      conferir(
        await tab("assinaturas_link").update({ status: "cancelado" }).eq("token", token).eq("status", "pendente"),
        "cancelar o link de assinatura",
        true
      );
      return true;
    };

    /* -------------------- links do prestador (v706, 17/12) -----------------
       O serviço a executar (o prestador colhe a assinatura do cliente) e o recibo
       a assinar. Tabela e funções públicas em supabase/prestador-link.sql. */
    adapter.criarLinkPrest = async function (dados) {
      var r = conferir(
        await tab("prestador_links").insert(dados).select("token,expira_em").single(),
        "criar o link do prestador",
        false
      );
      return r.data;
    };
    adapter.linksPrestDe = async function (refId) {
      var r = conferir(
        await tab("prestador_links")
          .select("token,tipo,ref_id,ref_numero,prestador,status,criado_em,criado_por,expira_em,concluido_em,assinante_nome,aplicado_em")
          .eq("ref_id", refId).order("criado_em", { ascending: false }).limit(50),
        "ler os links do prestador",
        false
      );
      return r.data || [];
    };
    /* concluídos pelo prestador e ainda não trazidos para o sistema */
    adapter.linksPrestNovos = async function (loja) {
      var q = tab("prestador_links")
        .select("token,loja,tipo,ref_id,ref_numero,prestador_id,prestador,assinatura,assinante_nome,foto,obs,concluido_em")
        .eq("status", "concluido").is("aplicado_em", null).limit(30);
      if (ehTexto(loja)) q = q.eq("loja", loja);
      var r = conferir(await q, "ler os links concluídos pelo prestador", false);
      return r.data || [];
    };
    /* um aparelho só traz cada link: marca antes; se der errado, solta */
    adapter.reservarLinkPrest = async function (token) {
      var r = conferir(
        await tab("prestador_links").update({ aplicado_em: new Date().toISOString() })
          .eq("token", token).is("aplicado_em", null).select("token"),
        "reservar o link do prestador",
        false
      );
      return !!(r.data && r.data.length);
    };
    adapter.soltarLinkPrest = async function (token) {
      conferir(
        await tab("prestador_links").update({ aplicado_em: null }).eq("token", token),
        "soltar o link do prestador",
        false
      );
      return true;
    };
    adapter.cancelarLinkPrest = async function (token) {
      conferir(
        await tab("prestador_links").update({ status: "cancelado" }).eq("token", token).eq("status", "pendente"),
        "cancelar o link do prestador",
        true
      );
      return true;
    };

    /* -------------------- extensões úteis --------------------------------- */

    /* RESUMO DA COLECAO (v349): numa chamada so, quantos documentos existem e quando foi a
       ULTIMA gravacao. E a pergunta que decide se a entrada pode usar o que esta guardado no
       aparelho: carimbo igual e contagem igual = nada mudou, nao se baixa nada.
       Medido no banco dele: 59 ms para os 22.339 cadastros, sem indice novo. */
    adapter.resumo = async function (colecao, filtros) {
      filtros = filtrosDaEmpresa(colecao, filtros);
      var fonte = (filtros.fonte === "docs_sem_anexo") ? "docs_sem_anexo" : TABELA;
      var q = tab(fonte).select("atualizado_em", { count: "exact" }).eq("colecao", colecao);
      if (ehTexto(filtros.loja)) {
        if (!lojaSegura(filtros.loja)) estourar(ErroBanco("Loja inválida no filtro.", colecao, null));
        q = filtros.lojaEstrita ? q.eq("loja", filtros.loja) : q.or("loja.eq." + filtros.loja + ",loja.is.null");
      }
      var r = conferir(await q.order("atualizado_em", { ascending: false }).limit(1), "resumo " + colecao);
      var linhas = r.data || [];
      return {
        total: (typeof r.count === "number" ? r.count : linhas.length),
        ultima: linhas.length ? String(linhas[0].atualizado_em || "") : ""
      };
    };

    /* so o que mudou depois do carimbo, no mesmo formato de sempre */
    adapter.mudancas = function (colecao, desde, filtros) {
      var f = {};
      Object.keys(filtros || {}).forEach(function (k) { f[k] = filtros[k]; });
      f.desde = desde;
      return buscarColecao(colecao, null, f);
    };

    /* AVISO DE MUDANÇA ENTRE APARELHOS (v541): UM canal por aparelho, o PRIVADO da empresa
       aberta ("sinal:mf" / "sinal:wf"). O banco manda só {c, id, op, por} (o gatilho
       docs_sinal_mudanca, supabase/sinal-mudancas.sql); o dado é buscado depois, por
       db.mudancas, só do que mudou. aoEstado recebe "ok" / "fora" para o sistema ligar a
       conferência de reserva. Reconecta sozinho (1 s → 30 s). Devolve {cancelar, reabrir}. */
    adapter.ouvirSinais = function (loja, aoSinal, aoEstado) {
      if (!lojaSegura(loja)) estourar(ErroBanco("Loja inválida no aviso de mudança: " + loja, "sinal", null));
      var vivo = true, canal = null, timerRetry = null, espera = 1000, trocando = false;
      function estado(s) { if (aoEstado) { try { aoEstado(s); } catch (e) { /* ignora */ } } }
      function fechar() {
        if (!canal) return;
        trocando = true;
        try { sb.removeChannel(canal); } catch (e) { /* ignora */ }
        canal = null; trocando = false;
      }
      function agendarRetry() {
        estado("fora");
        if (!vivo || timerRetry) return;
        timerRetry = setTimeout(function () {
          timerRetry = null; espera = Math.min(espera * 2, 30000); abrir();
        }, espera);
      }
      async function abrir() {
        if (!vivo) return;
        fechar();
        /* canal privado: o Realtime confere a regra de acesso com o login de quem ouve */
        try {
          var ss = await sb.auth.getSession();
          var tk = ss && ss.data && ss.data.session && ss.data.session.access_token;
          if (tk) await sb.realtime.setAuth(tk);
        } catch (e) { /* sem sessão: o canal recusa e a reserva de 30 s assume */ }
        if (!vivo) return;
        var meu = sb.channel("sinal:" + loja, { config: { private: true } });
        canal = meu;
        meu.on("broadcast", { event: "mudou" }, function (msg) {
          if (meu !== canal) return;
          try { aoSinal((msg && msg.payload) || {}); } catch (e) { console.warn("aviso de mudança", e); }
        });
        meu.subscribe(function (st, err) {
          if (!vivo || meu !== canal) return;
          if (st === "SUBSCRIBED") { espera = 1000; estado("ok"); }
          else if (st === "CHANNEL_ERROR" || st === "TIMED_OUT") {
            if (err) anotar(traduzir(err, "aviso de mudança"));
            agendarRetry();
          } else if (st === "CLOSED") { if (!trocando) agendarRetry(); }
        });
      }
      abrir();
      return {
        cancelar: function () {
          vivo = false;
          if (timerRetry) { clearTimeout(timerRetry); timerRetry = null; }
          fechar(); estado("fora");
        },
        reabrir: function () { if (!vivo) return; if (timerRetry) { clearTimeout(timerRetry); timerRetry = null; } espera = 1000; abrir(); }
      };
    };

    /* monta um snap (o formato que o sistema inteiro consome) a partir de uma lista que veio
       do aparelho: e assim que o guardado local entra sem mudar uma linha do carregar() */
    adapter.snapDeLista = function (lista, total) {
      var linhas = (lista || []).map(function (o) {
        return { id: (o && o.id) || "", data: o };
      });
      return fazerQuerySnap(linhas, typeof total === "number" ? total : linhas.length);
    };

    /* total real no banco — para a tela dizer "mostrando 500 de 3.212" */
    adapter.contar = async function (colecao, filtros) {
      filtros = filtrosDaEmpresa(colecao, filtros);
      var q = tab(TABELA).select("id", { count: "exact", head: true }).eq("colecao", colecao);
      if (ehTexto(filtros && filtros.loja)) {
        if (!lojaSegura(filtros.loja)) estourar(ErroBanco("Loja inválida no filtro.", colecao, null));
        q = filtros.lojaEstrita ? q.eq("loja", filtros.loja) : q.or("loja.eq." + filtros.loja + ",loja.is.null");
      }
      var r = conferir(await q, "contar " + colecao);
      return r.count || 0;
    };

    /* backup diário: devolve {colecao:[documentos]} pronto para virar JSON.

       LISTA BRANCA, não lista negra. Só as 18 coleções de dados entram. Ficam de
       fora, de propósito:
         rh / facial / ponto_fotos -> CPF, salário, CTPS/PIS, biometria;
         config                    -> config/usuarios ainda guarda o cadastro
                                      antigo dos 7 colaboradores (hash de senha,
                                      CPF, RG, filhos, salário, VR, CTPS, PIS e a
                                      foto facial em base64) e config/celebracoes
                                      guarda a data de nascimento de todo mundo.
       As demais configurações (empresa, formas de pagamento, metas, funções,
       faixas de comissão...) VÃO no backup, documento a documento, porque sem
       elas o JSON não serve para restaurar nada. */
    adapter.exportar = async function (filtros) {
      var saida = {};
      var i, nome;

      for (i = 0; i < COLECOES_DADOS.length; i++) {
        nome = COLECOES_DADOS[i];
        /* de/ate só valem onde existe campo de data mapeado (produtos e centros
           não têm): o filtro de loja continua valendo para todas. */
        var f = filtros;
        if (f && (ehTexto(f.de) || ehTexto(f.ate)) && !campoDataDe(nome)) {
          f = {};
          Object.keys(filtros).forEach(function (k) {
            if (k !== "de" && k !== "ate") f[k] = filtros[k];
          });
        }
        var snap = await buscarColecao(nome, null, f);
        saida[nome] = snap.docs.map(function (d) { var o = d.data() || {}; o.id = d.id; return o; });
      }

      /* config: documento a documento, pulando o que tem dado pessoal */
      var cfg = await buscarColecao("config", null, null);
      saida.config = cfg.docs
        .filter(function (d) { return CONFIG_NAO_EXPORTA.indexOf(d.id) < 0; })
        .map(function (d) { var o = d.data() || {}; o.id = d.id; return o; });

      return saida;
    };

    /* Uma ida ao banco para saber se ele responde E se este acesso É ALGUÉM.
       Só conferir a conectividade não bastava: um usuário do Auth sem linha em
       public.perfis passa por todas as policies com "0 linhas e nenhum erro" —
       o sistema abria inteiro, vazio, sem avisar nada, e só estourava lá na
       frente, no primeiro INSERT. */
    adapter.testar = async function () {
      var s = await adapter.auth.sessao();
      if (!s || !s.user) throw anotar(ErroBanco("Ninguém está logado.", "testar conexão", null));
      var p = await adapter.perfil();
      if (!p) {
        throw anotar(ErroBanco(
          "Este acesso ainda não tem colaborador cadastrado — peça ao Administrador " +
          "para cadastrar você em Equipe antes de usar o sistema.", "testar conexão", null
        ));
      }
      if (p.ativo === false) {
        throw anotar(ErroBanco("Este colaborador está inativo — fale com o Administrador.", "testar conexão", null));
      }
      conferir(
        await tab(TABELA).select("id", { count: "exact", head: true }).eq("colecao", "config"),
        "testar conexão"
      );
      return true;
    };

    /* -------------------- perfis: gravação e carimbos ---------------------
       Os três métodos abaixo são chamados pelo INTEGRACAO.md (itens 3b, 14, 21 e
       23). Sem eles o "Salvar colaborador" estoura com
       "db.perfilGravar is not a function" e — pior — o consentimento LGPD da
       foto de ponto cai num catch silencioso enquanto a foto é gravada. */

    /* substitui o antigo gravarUsuarios(): identidade + jornada em public.perfis.
       A RLS só deixa o Administrador gravar aqui — é isso que queremos. */
    adapter.perfilGravar = async function (linha) {
      if (!linha || typeof linha !== "object" || !ehTexto(linha.user_id)) {
        throw anotar(ErroBanco(
          "perfilGravar: informe o user_id do colaborador (crie o acesso no painel do Supabase primeiro).",
          "gravar perfil", null
        ));
      }
      if (!ehTexto(linha.nome) || !ehTexto(linha.funcao)) {
        throw anotar(ErroBanco("perfilGravar: nome e função são obrigatórios.", "gravar perfil", null));
      }
      conferir(
        await tab("perfis").upsert(linha, { onConflict: "user_id" }),
        "gravar perfil",
        true
      );
      return true;
    };

    /* HORA DO SERVIDOR (05/11): a trava do ponto usa a hora do banco, não a do aparelho
       (supabase/hora-servidor.sql). Devolve o texto do timestamptz. */
    adapter.horaServidor = async function () {
      var r = conferir(await rpc("hora_servidor"), "hora do servidor", true);
      return r.data || null;
    };

    /* LEMBRETE DE PONTO (05/11): o celular de cada pessoa (supabase/lembrete-ponto.sql).
       Cada um grava só o próprio (RLS); o nome vem do perfil, no banco. O Administrador lê a lista. */
    adapter.registrarCelularPonto = async function (o) {
      var s = await adapter.auth.sessao();
      var uid = s && s.user && s.user.id;
      if (!uid) throw new Error("sem sessão para registrar o celular");
      var linha = Object.assign({}, o, { user_id: uid });
      conferir(await comSessao(function () {
        return tab("dispositivos_ponto").upsert(linha, { onConflict: "user_id,aparelho" });
      }), "registrar o celular do lembrete de ponto", true);
      return true;
    };
    /* PEDIDO DE AJUSTE DO PONTO (05/11, defeito da v511): pelas funções do banco, que só
       acrescentam o pedido no ponto do próprio colaborador (supabase/pedido-ajuste-ponto.sql) */
    adapter.pedirAjustePonto = async function (loja, dia, id, solicitacoes) {
      var r = await comSessao(function () {
        return rpc("pedir_ajuste_ponto", { p_loja: loja, p_data: dia, p_id: id || null, p_solicitacoes: solicitacoes });
      });
      /* a recusa da regra (dia futuro, pedido repetido...) já vem em português: mostra como está */
      if (r && r.error && r.error.code === "P0001") throw new Error(r.error.message);
      conferir(r, "pedir ajuste do ponto", true);
      return r.data;
    };
    adapter.marcarVistasPonto = async function (loja) {
      var r = await comSessao(function () { return rpc("marcar_respostas_vistas_ponto", { p_loja: loja }); });
      conferir(r, "marcar respostas do ponto como vistas", true);
      return r.data || 0;
    };
    /* USO SEM INTERNET E SEM PONTO (05/11, proposta B): o celular manda o que anotou; o Administrador le */
    adapter.registrarUsoSemPonto = async function (o) {
      conferir(await comSessao(function () { return tab("uso_sem_ponto").insert(o); }), "registrar uso sem ponto", true);
      return true;
    };
    adapter.usosSemPonto = async function (desde) {
      var r = conferir(await tab("uso_sem_ponto").select("id,nome,loja,dia,de,ate,motivo,criado_em")
        .gte("dia", desde).order("criado_em", { ascending: false }).limit(200), "usos sem ponto", false);
      return r.data || [];
    };
    adapter.celularesPonto = async function () {
      var r = conferir(await tab("dispositivos_ponto")
        .select("nome,tipo,permissao,ativo,atualizado_em,modelo").limit(500), "celulares do lembrete de ponto", false);
      return r.data || [];
    };

    /* carimba perfis.ultimo_acesso sem abrir update de perfis para o cliente
       (que deixaria qualquer um trocar a própria função) */
    adapter.registrarAcesso = async function () {
      var r = conferir(await rpc("registrar_acesso"), "registrar acesso", true);
      return r.data || null;
    };

    /* LGPD art. 11 — chamado no aceite da PRIMEIRA batida com foto.
       Devolve o carimbo (timestamptz). Se isto falhar, NÃO grave a foto: guardar
       biometria sem a prova do consentimento é exatamente o que a ANPD cobra. */
    adapter.registrarConsentimentoFacial = async function () {
      var r = conferir(await rpc("registrar_consentimento_facial"), "registrar consentimento", true);
      return r.data || null;
    };

    /* -------------------- gravação em LOTE (importações) -------------------
       Importar 24 mil clientes um a um seria uma requisição por cliente — horas.
       Aqui vai tudo em blocos de 500 no mesmo upsert: ~50 requisições.
       Devolve {gravados, blocos}. Erro em um bloco estoura como qualquer gravação,
       e os blocos anteriores JÁ ESTÃO gravados (a importação continua de onde parou,
       porque quem chama pula o que já existe). */
    /* v543: GRAVAÇÃO "TUDO OU NADA" — vários registros de coleções diferentes num comando só.
       Vai num único upsert na tabela docs: o banco grava todos ou nenhum (se uma linha for
       recusada, nenhuma fica). Usada onde uma ação não pode ficar pela metade (estorno da
       entrada de nota: estoque, custo, contas e a nota juntos). lista = [{colecao, obj}]. */
    adapter.gravarJuntos = async function (lista) {
      if (!Array.isArray(lista) || !lista.length) throw new Error("gravarJuntos(): lista vazia.");
      if (lista.length > 1000) throw new Error("gravarJuntos(): no máximo 1.000 registros de uma vez.");
      /* v674: a mesma trava da assinatura do pedido (protegerAssinaturaPedido) */
      for (var ip = 0; ip < lista.length; ip++) {
        var xp = lista[ip];
        if (xp && xp.colecao === "pedidos" && xp.obj && typeof xp.obj === "object" && ehTexto(xp.obj.id)) {
          var cp = {};
          Object.keys(xp.obj).forEach(function (k) { if (xp.obj[k] !== undefined) cp[k] = xp.obj[k]; });
          await protegerAssinaturaPedido(cp, xp.obj, xp.obj.id);
        }
      }
      var vistos = {};
      var linhas = lista.map(function (x) {
        var colecao = x && x.colecao, obj = x && x.obj;
        if (!ehTexto(colecao)) throw new Error("gravarJuntos(): informe a coleção.");
        if (obj === null || typeof obj !== "object" || !ehTexto(obj.id)) {
          throw new Error("gravarJuntos(" + colecao + "): todo objeto precisa de id.");
        }
        var chave = colecao + "/" + obj.id;
        if (vistos[chave]) throw new Error("gravarJuntos(): " + chave + " repetido.");
        vistos[chave] = 1;
        var campo = campoLojaDe(colecao), corpo = {};
        Object.keys(obj).forEach(function (k) { if (obj[k] !== undefined) corpo[k] = obj[k]; });
        var loja = null;
        if (campo) loja = ehTexto(corpo[campo]) ? corpo[campo] : (ehTexto(adapter.lojaPadrao) ? adapter.lojaPadrao : null);
        return { colecao: colecao, id: corpo.id, loja: loja, data: corpo };
      });
      conferir(
        await comSessao(function () { return tab(TABELA).upsert(linhas, { onConflict: "colecao,id" }); }),
        "gravar " + linhas.length + " registros juntos",
        true
      );
      return { gravados: linhas.length };
    };

    adapter.gravarVarios = async function (colecao, lista, ops) {
      if (!ehTexto(colecao)) throw new Error("gravarVarios(): informe a coleção.");
      if (!Array.isArray(lista)) throw new Error("gravarVarios(): informe uma lista de objetos.");
      var campo = campoLojaDe(colecao);
      var linhas = lista.map(function (obj) {
        if (obj === null || typeof obj !== "object" || !ehTexto(obj.id)) {
          throw new Error("gravarVarios(" + colecao + "): todo objeto precisa de id.");
        }
        var corpo = {};
        Object.keys(obj).forEach(function (k) { if (obj[k] !== undefined) corpo[k] = obj[k]; });
        var loja = null;
        if (campo) loja = ehTexto(corpo[campo]) ? corpo[campo] : (ehTexto(adapter.lojaPadrao) ? adapter.lojaPadrao : null);
        return { colecao: colecao, id: corpo.id, loja: loja, data: corpo };
      });
      var tam = (ops && +ops.bloco > 0) ? Math.min(+ops.bloco, 1000) : 500;
      var gravados = 0, blocos = 0;
      for (var i = 0; i < linhas.length; i += tam) {
        var parte = linhas.slice(i, i + tam);
        conferir(
          await comSessao(function () { return tab(TABELA).upsert(parte, { onConflict: "colecao,id" }); }),
          "gravar " + parte.length + " de " + colecao,
          true
        );
        gravados += parte.length; blocos++;
        if (ops && typeof ops.aoAndar === "function") { try { ops.aoAndar(gravados, linhas.length); } catch (e) {} }
      }
      return { gravados: gravados, blocos: blocos };
    };

    /* ============ LER VÁRIAS COLEÇÕES NUM PEDIDO SÓ (13/10) ================
       MEDIDO NO BANCO DELE, com o sistema aberto no navegador: uma chamada sozinha
       responde em 90 ms, mas a ABERTURA dispara 70 de uma vez e a última resposta só
       chega aos 12,6 SEGUNDOS — quase toda coleção pequena levava os mesmos ~1,4 s,
       que é a assinatura de FILA, não de dado pesado. As 19 configurações sozinhas
       somavam 26 s esperando a vez.
       Como `docs` é UMA tabela com a coluna `colecao`, várias coleções cabem no mesmo
       pedido. Medido: as 15 configurações numa chamada = 175 ms (contra 19 chamadas);
       seis coleções numa chamada = 206 ms (contra 672 ms uma a uma, e ~8 s na fila).

       SEGURANÇA DA COMPLETUDE: o pedido vai com teto de PAGINA linhas. Se voltar
       CHEIO, alguma coleção do grupo pode ter sido cortada — e aí isto devolve null,
       para quem chamou ler aquelas coleções uma a uma, do jeito de sempre. Vindo menos
       que o teto, veio tudo: não há offset nem corte possível. */
    adapter.varias = async function (colecoes, teto) {
      if (!Array.isArray(colecoes) || !colecoes.length) return {};
      colecoes.forEach(function (c) {
        if (!nomeSeguro(c)) estourar(ErroBanco("Coleção inválida no grupo: " + c, c, null));
      });
      var lim = Math.max(1, Math.min(typeof teto === "number" ? teto : PAGINA, PAGINA));
      var r = conferir(
        await naFila(function () {
          return tab(TABELA).select("colecao,id,data,loja")
            .in("colecao", colecoes)
            .order("colecao", { ascending: true }).order("id", { ascending: true })
            .limit(lim);
        }),
        "ler " + colecoes.join("+")
      );
      var linhas = r.data || [];
      if (linhas.length >= lim) return null;       /* pode ter vindo cortado: lê uma a uma */
      var porColecao = {};
      colecoes.forEach(function (c) { porColecao[c] = []; });
      linhas.forEach(function (l) {
        /* só a empresa aberta (e o que é das duas): veja filtrosDaEmpresa */
        if (porColecao[l.colecao] && daEmpresaAberta(l.colecao, l.loja)) porColecao[l.colecao].push(l);
      });
      var saida = {};
      colecoes.forEach(function (c) { saida[c] = fazerQuerySnap(porColecao[c], porColecao[c].length); });
      return saida;
    };

    /* todas as configurações de uma vez (eram 19 idas ao banco, viram 1).
       Devolve um mapa nome -> o MESMO snapshot que db.doc("config/x").get() devolve,
       inclusive para a que não existe (exists=false), senão o boot leria undefined. */
    /* ganchos de teste: a tradução do id da configuração por empresa */
    adapter.idConfigReal = function (c, id, loja) { return idConfigReal(c, id, loja); };
    adapter.idConfigVisivel = function (c, id) { return idConfigVisivel(c, id); };
    adapter.configs = async function (nomes) {
      var r = conferir(
        await naFila(function () {
          return tab(TABELA).select("id,data,loja").eq("colecao", "config").limit(PAGINA);
        }),
        "ler config"
      );
      /* as configurações são de cada empresa (23/10): aqui chega o id REAL (com o prefixo
         da loja, quando houver) e o sistema conhece o id sem ele. A RLS do banco já entrega
         só as da empresa de quem está logado, então basta tirar o prefixo. */
      /* O ID EXATO DA EMPRESA ABERTA (29/10). Antes, tirando o prefixo de TODAS as linhas, quem
         enxerga as duas empresas recebia "metas" e "wf:metas" com o mesmo nome — e valia a que
         o banco devolvesse por último, ora a da Minas Filtros, ora a da WF. */
      var porId = {};
      (r.data || []).forEach(function (l) { porId[l.id] = l.data; });
      var achados = {};
      Object.keys(porId).forEach(function (idReal) {
        var vis = idConfigVisivel("config", idReal);
        if (idConfigReal("config", vis, adapter.lojaPadrao) === idReal) achados[vis] = porId[idReal];
      });
      var saida = {};
      (Array.isArray(nomes) ? nomes : Object.keys(achados)).forEach(function (n) {
        saida[n] = Object.prototype.hasOwnProperty.call(achados, n)
          ? fazerDocSnap(n, achados[n], true)
          : fazerDocSnap(n, undefined, false);
      });
      return saida;
    };

    /* -------------------- rastreio dos vendedores (14/10) -----------------
       Fica FORA de `docs` de propósito: `docs` é lida inteira na entrada do
       sistema, e milhares de pontos por dia deixariam a abertura lenta outra
       vez (lição das v331–v343). São duas tabelas próprias, com regra de acesso
       no banco: o vendedor só grava e lê o que é dele; Gerente e Administrador
       leem tudo. Toda gravação aqui confere a resposta. */
    adapter.rastro = {
      /* a credencial que o aplicativo do celular precisa para gravar sozinho,
         com a tela desligada. Nada é inventado: sai da sessão de verdade. */
      sessaoParaApp: async function () {
        /* v547: o aplicativo não renova nada, então leva o token mais novo que houver */
        var s = await adapter.auth.sessaoFresca(300);
        if (!s) return null;
        /* v547: O REFRESH TOKEN NÃO VAI MAIS PARA O APLICATIVO. Era daqui que nascia a queda da
           sessão: o aplicativo da localização renovava por conta própria, com o mesmo refresh
           token da página, e o banco derrubava a sessão inteira ("refresh_token_already_used").
           Agora quem renova é só a página, que entrega o token novo ao aplicativo a cada
           renovação (entregarSessaoAoApp). Sem refresh token, o `renovar()` do aplicativo sai
           na primeira linha e não toca na sessão — vale para o aplicativo já instalado. */
        return { url: String(url || "").replace(/\/+$/, ""), chave: chaveAnon, token: s.access_token || "",
          refresh: "", expira: s.expires_at || 0 };
      },
      gravarPontos: async function (linhas) {
        if (!linhas || !linhas.length) return 0;
        var r = await naFila(function () { return tab("rastro_pontos").insert(linhas); });
        conferir(r, "gravar o trajeto", true);
        return linhas.length;
      },
      pontos: async function (vendedor, de, ate) {
        var q = tab("rastro_pontos").select("em,lat,lng,precisao,velocidade,parado,vendedor")
          .gte("em", de).lte("em", ate).order("em", { ascending: true }).limit(5000);
        if (ehTexto(vendedor)) q = q.eq("vendedor", vendedor);
        var r = await naFila(function () { return q; });
        return conferir(r, "ler o trajeto").data || [];
      },
      paradas: async function (vendedor, de, ate) {
        var q = tab("rastro_paradas").select("*")
          .gte("inicio", de).lte("inicio", ate).order("inicio", { ascending: true }).limit(1000);
        if (ehTexto(vendedor)) q = q.eq("vendedor", vendedor);
        var r = await naFila(function () { return q; });
        return conferir(r, "ler as paradas").data || [];
      },
      /* os pontos mais recentes de todos: é por eles que o sistema vê quem
         parou de registrar (saiu do sistema ou o celular matou o aplicativo) */
      /* ONDE CADA VENDEDOR ESTA AGORA (20/10, pedido dele): le so os pontos dos ULTIMOS
         MINUTOS, nunca o dia inteiro — e a tela do "agora" repete de minuto em minuto.
         O indice (em) ja existe no banco, entao a leitura e barata; nada foi criado la. */
      ondeEstao: async function (minutos) {
        var desde = new Date(Date.now() - (minutos || 60) * 60000).toISOString();
        var r = await naFila(function () {
          return tab("rastro_pontos").select("vendedor,em,lat,lng,precisao,bateria,parado,loja")
            .gte("em", desde).order("em", { ascending: false }).limit(400);
        });
        var lista = conferir(r, "ler onde cada vendedor esta").data || [], ult = {};
        /* a lista vem do mais novo para o mais antigo: o primeiro de cada nome e o ultimo ponto */
        lista.forEach(function (p) { if (!ult[p.vendedor]) ult[p.vendedor] = p; });
        return Object.keys(ult).map(function (k) { return ult[k]; });
      },
      /* o ultimo ponto de UM vendedor: serve para quem nao apareceu na janela do "agora"
         (celular desligado, sem internet). Usa o indice (vendedor, em DESC) que ja existe. */
      ultimoDe: async function (vendedor) {
        var r = await naFila(function () {
          return tab("rastro_pontos").select("vendedor,em,lat,lng,precisao,bateria,parado")
            .eq("vendedor", vendedor).order("em", { ascending: false }).limit(1);
        });
        var l = conferir(r, "ler o ultimo ponto").data || [];
        return l[0] || null;
      },
      ultimosPontos: async function (quantos) {
        var r = await naFila(function () {
          return tab("rastro_pontos").select("vendedor,em,lat,lng")
            .order("em", { ascending: false }).limit(quantos || 300);
        });
        return conferir(r, "ler os últimos pontos").data || [];
      },
      /* as paradas que viraram aviso e ainda estão no dia */
      avisos: async function (de) {
        var r = await naFila(function () {
          return tab("rastro_paradas").select("*")
            .not("avisado_em", "is", null)
            .eq("com_atendimento", false).eq("na_loja", false).eq("no_almoco", false)
            .gte("inicio", de).order("inicio", { ascending: false }).limit(100);
        });
        return conferir(r, "ler os avisos do rastreio").data || [];
      },
      /* as que o sistema ainda não conferiu (atendimento, loja, almoço) */
      paradasACoferir: async function (de) {
        var r = await naFila(function () {
          return tab("rastro_paradas").select("*").is("conferido_em", null)
            .gte("inicio", de).not("fim", "is", null)
            .order("inicio", { ascending: true }).limit(300);
        });
        return conferir(r, "ler as paradas").data || [];
      },
      atualizarParada: async function (id, campos) {
        var r = await naFila(function () {
          return tab("rastro_paradas").update(campos).eq("id", id);
        });
        conferir(r, "atualizar a parada", true);
        return true;
      },
      /* ---- CHAVE PRÓPRIA DO APARELHO (17/11, v573) ----
         A página cria a chave quando a pessoa entra; o aplicativo grava a localização com
         ela, sem sessão e sem renovar nada (era daí que vinham os 401 com a tela apagada).
         A chave sai do banco UMA vez, em texto: depois lá fica só a impressão digital. */
      criarChaveAparelho: async function (aparelho, modelo) {
        var r = await naFila(function () {
          return rpc("rastro_chave_criar", { p_aparelho: aparelho, p_modelo: modelo || null });
        });
        return conferir(r, "criar a chave do aparelho", true).data || null;
      },
      revogarChaveAparelho: async function (id, aparelho, motivo) {
        var r = await naFila(function () {
          return rpc("rastro_chave_revogar", { p_id: id || null, p_aparelho: aparelho || null, p_motivo: motivo || null });
        });
        return conferir(r, "revogar a chave do aparelho", true).data || null;
      },
      chavesAtivas: async function () {
        var r = await naFila(function () { return rpc("rastro_chaves_ativas"); });
        return conferir(r, "ler os aparelhos com chave").data || [];
      },
      /* A MESMA LISTA, COM A VERSÃO DO APLICATIVO (22/12, v722): a função nova
         `rastro_aparelhos` traz `app_versao` e `app_versao_em` além do que a de antes já
         trazia. ENQUANTO O SQL NÃO FOR APLICADO ela não existe no banco, e aí isto volta
         sozinho para a lista de sempre — a tela abre igual, só sem a coluna da versão. */
      aparelhos: async function () {
        try {
          var r = await naFila(function () { return rpc("rastro_aparelhos"); });
          return conferir(r, "ler os aparelhos").data || [];
        } catch (e) {
          var v = await naFila(function () { return rpc("rastro_chaves_ativas"); });
          var lista = conferir(v, "ler os aparelhos com chave").data || [];
          try { lista.semVersao = true; } catch (e2) { }
          return lista;
        }
      },
      /* os pontos que a função recusou, com o motivo: nada some calado */
      recusados: async function (quantos) {
        var r = await naFila(function () {
          return tab("rastro_recusados").select("recebido_em,vendedor,loja,aparelho,em,lat,lng,motivo")
            .order("recebido_em", { ascending: false }).limit(quantos || 300);
        });
        return conferir(r, "ler os pontos recusados").data || [];
      },
      /* LGPD: apaga os pontos passados de N dias. As paradas ficam como histórico. */
      limpar: async function (dias) {
        var r = await naFila(function () {
          return rpc("limpar_rastro_antigo", { p_dias: dias || 90 });
        });
        return conferir(r, "limpar o rastreio antigo").data || 0;
      }
    };

    /* -------------------- superfície principal ---------------------------- */
    adapter.collection = refColecao;
    adapter.doc = refCaminho;
    adapter.campoLojaDe = campoLojaDe;
    adapter.campoDataDe = campoDataDe;

    /* Opcional: deixa o boot antigo (db=await claude.use("db")) funcionar sem
       edição. Prefira trocar a linha 10924 do HTML — está no INTEGRACAO.md. */
    adapter.instalarAtalhoClaude = function () {
      window.claude = window.claude || {};
      window.claude.use = async function (nome) {
        if (nome === "db") return adapter;
        throw new Error("claude.use(\"" + nome + "\") não existe fora do artifact.");
      };
      return adapter;
    };

    return adapter;
  }

  window.criarDbSupabase = criarDbSupabase;
  /* só para o teste automático da sessão vencida (testes/medicao/teste-sessao.js): nada aqui é
     segredo e nada muda o funcionamento */
  window.__adapterTesteMF = { ehErroDeSessao: ehErroDeSessao, estado: SESSAO, liberar: liberarSessao };
})();
