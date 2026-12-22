/* MONTA O app/versao-app.json — o arquivo que o celular lê ao abrir para saber se há
   versão nova do aplicativo. Quem roda isto é o fluxo de compilação
   (.github/workflows/android.yml), SEMPRE depois de o arquivo de instalação já estar
   publicado no Releases.

   Por que existe (22/12/2026, versão 2.3): o fluxo escrevia o arquivo com um texto fixo
   ("Atualizacao do aplicativo da equipe.") e nunca marcava a atualização como
   obrigatória — e qualquer coisa escrita à mão no versao-app.json era apagada na
   compilação seguinte. Agora o texto e a obrigatoriedade vêm de app/novidades-app.json,
   que vai no commit e pode ser conferido ANTES de subir.

   Uso:  node app/monta-versao-app.js <codigo> <nome> <repositorio>
   Escreve o arquivo e mostra o que escreveu. Sem o novidades-app.json, mantém o texto
   de sempre e a atualização NÃO obrigatória — o comportamento antigo. */

var fs = require("fs");

var codigo = parseInt(process.argv[2] || "0", 10);
var nome = String(process.argv[3] || "");
var repo = String(process.argv[4] || "wagner-arch/minas-filtros-sistema");
if (!codigo || !nome) {
  console.error("Falta o código ou o nome da versão (node app/monta-versao-app.js 14 2.3 dono/repositorio).");
  process.exit(1);
}

var novidades = "Atualizacao do aplicativo da equipe.";
var obrigatoria = false;
try {
  var n = JSON.parse(fs.readFileSync("app/novidades-app.json", "utf8"));
  if (n && typeof n.novidades === "string" && n.novidades.trim()) novidades = n.novidades.trim();
  obrigatoria = n && n.obrigatoria === true;   /* só o true de verdade marca */
} catch (e) {
  console.log("Sem app/novidades-app.json (ou ilegível): segue o texto de sempre, não obrigatória.");
}

var fora = {
  versionCode: codigo,
  versionName: nome,
  arquivo: "https://github.com/" + repo + "/releases/latest/download/minas-filtros.apk",
  publicado: new Date().toISOString().replace(/\.\d+Z$/, "Z"),
  obrigatoria: obrigatoria,
  novidades: novidades
};

var texto = JSON.stringify(fora, null, 2) + "\n";
fs.writeFileSync("app/versao-app.json", texto);
console.log(texto);
