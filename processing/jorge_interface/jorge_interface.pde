import processing.serial.*;
import javax.swing.JOptionPane;
import java.text.Normalizer;
import java.io.File;
import java.io.ByteArrayOutputStream;
import javax.sound.sampled.*;
import java.awt.Toolkit;

import io.github.givimad.whisperjni.WhisperJNI;
import io.github.givimad.whisperjni.WhisperFullParams;
import io.github.givimad.whisperjni.WhisperContext;

// ===== CONFIG =====
final int BAUD_RATE = 9600;
final int W = 850;
final int H = 750;
final int LIMIAR_SILENCIO = 300;        // pico mínimo (0-32767) para considerar que houve fala
final int TEMPO_MAX_GRAVACAO = 10000;   // ms
final String MODO_TESTE = "Modo de teste (sem serial)";

// Estados da interface
final int ESPERA = 0, ESCUTANDO = 1, PROCESSANDO = 2, SUCESSO = 3, ERRO = 4;
volatile int estadoApp = ESPERA;
volatile int tempoEstado = 0;

// Textos (volatile: também são alterados por threads)
volatile String statusTexto = "Carregando IA de voz...";
volatile String subStatusTexto = "Isso leva alguns segundos.";
volatile String ultimaFala = "";
volatile String logComando = "Nenhuma fala reconhecida ainda.";
volatile String respostaPlaca = "";
volatile String erroIA = "";
volatile String falarTexto = "";

volatile boolean gravandoAudio = false;
volatile boolean falando = false;
volatile boolean micAtivo = true;
volatile boolean ledLigado = false;
int inicioGravacao = 0;

// Serial
volatile Serial porta;
String nomePorta = "";

// Microfone e Whisper
Mixer.Info[] mixers;
int mixerIndex = -1;
AudioFormat formatoAudio;
TargetDataLine microfone;
Thread threadGravacao;
WhisperJNI whisper;
WhisperContext ctx;
ByteArrayOutputStream bufferAudio;

// ===== PALETA RETRÔ ALARANJADA =====
color corCreme   = color(234, 215, 176);
color corLaranja = color(232, 100, 27);
color corQuente  = color(255, 122, 26);
color corBrasa   = color(255, 74, 20);
color corAmbar   = color(255, 161, 51);
color corClaro   = color(255, 208, 138);
color corFosco   = color(122, 74, 31);
color corSuave   = color(176, 116, 58);
color corFundo   = color(23, 13, 6);
color corPainel  = color(35, 20, 10);

PFont fontePixelNormal;
PFont fontePixelBold;

void setup() {
  size(850, 750);
  surface.setTitle("JORG-E - Controle por Voz");

  fontePixelNormal = createFont("Monospaced", 16, false);
  fontePixelBold = createFont("Monospaced.bold", 20, false);

  formatoAudio = new AudioFormat(16000, 16, 1, true, false);
  buscarMicrofones();
  thread("iniciarWhisper");   // carrega a IA em segundo plano
}

// ===== SERIAL =====
void escolherPortaModo() {
  String[] portas = Serial.list();
  String[] opcoes = new String[portas.length + 1];
  opcoes[0] = MODO_TESTE;
  for (int i = 0; i < portas.length; i++) opcoes[i + 1] = portas[i];

  Object escolha = JOptionPane.showInputDialog(
    null, "Escolha o modo ou a porta da placa:", "JORG-E - Porta / modo",
    JOptionPane.QUESTION_MESSAGE, null, opcoes,
    (porta == null) ? MODO_TESTE : nomePorta);

  if (escolha == null) return;
  fecharPorta();

  if (escolha.equals(MODO_TESTE)) {
    logComando = "Modo de teste ativado: nada é enviado à serial.";
    return;
  }

  try {
    porta = new Serial(this, (String) escolha, BAUD_RATE);
    porta.bufferUntil('\n');
    nomePorta = (String) escolha;
    logComando = "Conectado em " + nomePorta + ". Aguardando respostas da placa...";
  } catch (Exception e) {
    porta = null;
    definirEstado(ERRO, "Não foi possível abrir a porta", "Feche o Monitor Serial da Arduino IDE e tente de novo.");
  }
}

void fecharPorta() {
  if (porta != null) {
    porta.stop();
    porta = null;
    nomePorta = "";
    respostaPlaca = "";
  }
}

// Chamado automaticamente quando a placa responde (uma linha terminada em \n)
void serialEvent(Serial p) {
  String linha = p.readStringUntil('\n');
  if (linha == null) return;
  linha = linha.trim();
  if (linha.length() == 0) return;
  respostaPlaca = linha;
  if (linha.equals("LED_LIGADO")) ledLigado = true;
  else if (linha.equals("LED_DESLIGADO")) ledLigado = false;
}

boolean enviar(char c) {
  if (porta == null) return true;   // modo de teste: só simula
  try {
    porta.write(c);
    return true;
  } catch (Exception e) {
    return false;
  }
}

// ===== MICROFONE =====
DataLine.Info infoMic() {
  return new DataLine.Info(TargetDataLine.class, new AudioFormat(16000, 16, 1, true, false));
}

void buscarMicrofones() {
  mixers = AudioSystem.getMixerInfo();
  for (int i = 0; i < mixers.length; i++) {
    Mixer mixer = AudioSystem.getMixer(mixers[i]);
    if (mixer.isLineSupported(infoMic()) && abrirMicrofone(i)) {
      mixerIndex = i;
      break;
    }
  }
}

boolean abrirMicrofone(int index) {
  try {
    if (microfone != null && microfone.isOpen()) microfone.close();
    microfone = (TargetDataLine) AudioSystem.getMixer(mixers[index]).getLine(infoMic());
    microfone.open(formatoAudio);
    microfone.start();
    return true;
  } catch (Exception e) {
    microfone = null;
    return false;
  }
}

void trocarMicrofone() {
  if (mixers == null || mixers.length == 0 || gravandoAudio) return;
  for (int k = 1; k <= mixers.length; k++) {
    int idx = (mixerIndex + k) % mixers.length;
    Mixer mixer = AudioSystem.getMixer(mixers[idx]);
    if (mixer.isLineSupported(infoMic()) && abrirMicrofone(idx)) {
      mixerIndex = idx;
      logComando = "Microfone alterado: " + nomeMicAtual();
      return;
    }
  }
  logComando = "Nenhum outro microfone encontrado.";
}

String nomeMicAtual() {
  if (mixers == null || mixerIndex < 0) return "nenhum";
  return encurtar(mixers[mixerIndex].getName(), 44);
}

// ===== IA (WHISPER) =====
void iniciarWhisper() {
  try {
    WhisperJNI.loadLibrary();
    WhisperJNI.setLibraryLogger(null);
    whisper = new WhisperJNI();

    File arquivo = new File(sketchPath("data/ggml-small-q5_1.bin"));
    if (!arquivo.exists()) {
      erroIA = "Coloque ggml-small-q5_1.bin na pasta data/.";
      definirEstado(ERRO, "Modelo de voz não encontrado", erroIA);
      return;
    }
    ctx = whisper.init(arquivo.toPath());
    voltarEspera();
  } catch (Throwable e) {   // Throwable: falha de biblioteca nativa é Error, não Exception
    erroIA = "Erro ao carregar a IA: " + e.getMessage();
    definirEstado(ERRO, "Falha ao carregar a IA", erroIA);
  }
}

// ===== GRAVAÇÃO E TRANSCRIÇÃO =====
void iniciarGravacao() {
  if (!micAtivo) return;
  if (estadoApp == ESCUTANDO || estadoApp == PROCESSANDO || falando) return;

  if (ctx == null) {
    definirEstado(ERRO, "IA de voz não está pronta", erroIA.isEmpty() ? "Aguarde o carregamento do modelo." : erroIA);
    return;
  }
  if (microfone == null) {
    definirEstado(ERRO, "Microfone não encontrado", "Conecte um microfone e use Trocar microfone.");
    return;
  }

  microfone.flush();   // descarta áudio acumulado antes do clique
  bufferAudio = new ByteArrayOutputStream();
  gravandoAudio = true;
  inicioGravacao = millis();
  definirEstado(ESCUTANDO, "Ouvindo...", "Fale seu comando e clique no microfone para terminar.");

  threadGravacao = new Thread(() -> loopGravacao());
  threadGravacao.start();
}

void pararGravacao() {
  if (!gravandoAudio) return;
  gravandoAudio = false;
  definirEstado(PROCESSANDO, "Processando fala...", "Aguarde a transcrição.");
  thread("transcreverAudio");
}

void loopGravacao() {
  byte[] pedaco = new byte[2048];
  try {
    while (gravandoAudio) {
      int n = microfone.read(pedaco, 0, pedaco.length);
      if (n > 0) bufferAudio.write(pedaco, 0, n);
    }
  } catch (Exception e) {
    gravandoAudio = false;
    definirEstado(ERRO, "Falha no áudio", "O microfone parou de responder.");
  }
}

void transcreverAudio() {
  try {
    if (threadGravacao != null) threadGravacao.join(1000);   // espera a gravação terminar de escrever
    byte[] audioBytes = bufferAudio.toByteArray();

    if (audioBytes.length < 8000) {
      definirEstado(ERRO, "Áudio muito curto", "Fale por mais tempo antes de parar.");
      return;
    }

    float[] samples = new float[audioBytes.length / 2];
    int pico = 0;
    for (int i = 0; i < samples.length; i++) {
      short amostra = (short) ((audioBytes[i * 2 + 1] << 8) | (audioBytes[i * 2] & 0xFF));
      samples[i] = amostra / 32768.0f;
      pico = max(pico, abs(amostra));
    }

    // Silêncio: nem chama o Whisper (evita "alucinações" em áudio vazio)
    if (pico < LIMIAR_SILENCIO) {
      definirEstado(ERRO, "Silêncio detectado", "Não ouvi nada. Fale mais perto do microfone.");
      logComando = "Silêncio: nenhum som acima do limiar.";
      return;
    }

    WhisperFullParams params = new WhisperFullParams();
    params.language = "pt";

    int resultado = whisper.full(ctx, params, samples, samples.length);
    if (resultado != 0) {
      definirEstado(ERRO, "Erro na transcrição", "O modelo falhou. Tente de novo.");
      return;
    }

    StringBuilder texto = new StringBuilder();
    for (int i = 0; i < whisper.fullNSegments(ctx); i++) {
      texto.append(whisper.fullGetSegmentText(ctx, i));
    }

    String textoFinal = texto.toString().trim();
    if (textoFinal.length() > 0) {
      ultimaFala = textoFinal;
      processarTexto(textoFinal);
    } else {
      definirEstado(ERRO, "Nada foi ouvido", "Tente falar mais alto.");
    }
  } catch (Exception e) {
    definirEstado(ERRO, "Falha no áudio", "Erro ao processar a gravação.");
  }
}

// ===== COMANDOS =====
void processarTexto(String t) {
  String limpo = normalizar(t);

  boolean acaoDesligar = limpo.contains("desliga") || limpo.contains("apaga");
  boolean acaoLigar = !acaoDesligar && (limpo.contains("liga") || limpo.contains("acende"));

  if (limpo.contains("raiva") || limpo.contains("bravo")) {
    executarComando('R', "Expressão: Raiva", "Fiquei com raiva");
  } else if (limpo.contains("triste")) {
    executarComando('T', "Expressão: Triste", "Fiquei triste");
  } else if (limpo.contains("feliz") || limpo.contains("alegre")) {
    executarComando('F', "Expressão: Feliz", "Fiquei feliz");
  } else if (acaoDesligar) {
    executarComando('D', "LED desligado", "LED desligado");
  } else if (acaoLigar) {
    executarComando('L', "LED ligado", "LED ligado");
  } else {
    definirEstado(ERRO, "Instrução não reconhecida", "Tente dizer: acender led ou apagar led.");
    logComando = "Frase sem comando reconhecido.";
    falar("Não entendi. Pode repetir?");
  }
}

// resposta = "" para não falar (usado nos botões manuais)
void executarComando(char cmd, String detalhe, String resposta) {
  if (!enviar(cmd)) {
    definirEstado(ERRO, "Falha ao enviar à placa", "Verifique o cabo e escolha a porta de novo.");
    logComando = "Erro ao escrever na porta serial.";
    return;
  }

  if (porta == null) {   // modo de teste: simula o LED
    if (cmd == 'L') ledLigado = true;
    if (cmd == 'D') ledLigado = false;
    logComando = "TESTE: comando '" + cmd + "' identificado (nada enviado à serial).";
  } else {
    logComando = "Enviado à placa: '" + cmd + "'";
  }

  definirEstado(SUCESSO, "Comando reconhecido", detalhe);
  if (resposta.length() > 0) falar(resposta);
}

// ===== RESPOSTA POR VOZ =====
// Usa o espeak-ng (sudo apt install espeak-ng). Se não estiver instalado, toca um bip.
void falar(String texto) {
  falarTexto = texto;
  thread("falarEmThread");
}

void falarEmThread() {
  falando = true;
  try {
    Process p = new ProcessBuilder("espeak-ng", "-v", "pt-br", falarTexto).start();
    p.waitFor();
  } catch (Exception e) {
    Toolkit.getDefaultToolkit().beep();
  }
  tempoEstado = millis();   // mantém o resultado na tela por mais 4 s depois da fala
  falando = false;
}

// ===== AUXILIARES DE ESTADO E TEXTO =====
void definirEstado(int estado, String titulo, String detalhe) {
  statusTexto = titulo;
  subStatusTexto = detalhe;
  estadoApp = estado;
  tempoEstado = millis();
}

void voltarEspera() {
  estadoApp = ESPERA;
  if (!micAtivo) {
    statusTexto = "Microfone silenciado";
    subStatusTexto = "Clique em Ativar microfone para voltar a falar.";
  } else if (ctx == null) {
    if (erroIA.isEmpty()) {
      statusTexto = "Carregando IA de voz...";
      subStatusTexto = "Isso leva alguns segundos.";
    } else {
      statusTexto = "IA de voz indisponível";
      subStatusTexto = erroIA;
    }
  } else {
    statusTexto = "Aguardando instruções";
    subStatusTexto = "Clique no microfone e fale seu comando.";
  }
}

String normalizar(String t) {
  String s = Normalizer.normalize(t, Normalizer.Form.NFD);
  s = s.replaceAll("[\\p{InCombiningDiacriticalMarks}]", "");
  return s.toLowerCase().trim();
}

String encurtar(String t, int max) {
  if (t == null) return "";
  return t.length() > max ? t.substring(0, max - 1) + "…" : t;
}

boolean sobre(int x, int y, int w, int h) {
  return mouseX > x && mouseX < x + w && mouseY > y && mouseY < y + h;
}

// ===== DESENHO DA INTERFACE =====
void draw() {
  background(corFundo);
  textAlign(LEFT, TOP);

  if (gravandoAudio && millis() - inicioGravacao > TEMPO_MAX_GRAVACAO) pararGravacao();
  if (estadoApp > PROCESSANDO && !falando && millis() - tempoEstado > 4000) voltarEspera();

  desenharMoldura();
  desenharCabecalho();
  desenharPainelCentral();
  desenharBotoes();
  desenharLogs();
  desenharRodape();
}

void desenharMoldura() {
  noFill();
  stroke(corLaranja);
  strokeWeight(4);
  rect(20, 20, W - 40, H - 40, 20);
}

void desenharCabecalho() {
  fill(corLaranja);
  textFont(fontePixelBold, 28);
  textAlign(LEFT, TOP);
  text("Controle de LED por voz", 40, 40);

  fill(corCreme);
  textFont(fontePixelNormal, 14);
  if (porta == null) {
    text("MODO DE TESTE | Reconhecimento de voz sem serial", 40, 80);
    text("Comandos apenas exibidos na tela. Nenhuma porta serial aberta.", 40, 105);
  } else {
    text("MODO SERIAL | Conectado em " + nomePorta, 40, 80);
    text("Comandos enviados à placa por serial (" + BAUD_RATE + " baud).", 40, 105);
  }

  desenharBotao(40, 135, 220, 40, "Escolher porta / modo", false);
}

void desenharPainelCentral() {
  noStroke();
  fill(corPainel);
  rect(40, 200, W - 80, 180, 12);

  int centroY = 290;
  desenharIconeEstado(100, centroY);

  color corTitulo = (estadoApp == ERRO) ? corBrasa : ((estadoApp == SUCESSO) ? corAmbar : corLaranja);
  textAlign(LEFT, TOP);
  fill(corTitulo);
  textFont(fontePixelBold, 24);
  text(statusTexto, 160, centroY - 20);

  fill(corCreme);
  textFont(fontePixelNormal, 16);
  text(subStatusTexto, 160, centroY + 15);

  desenharIconeMic(W - 120, centroY, micAtivo);

  fill(corSuave);
  textFont(fontePixelNormal, 12);
  text("Clique no microfone para iniciar e clique de novo para terminar a gravação.", 60, 355);
}

// Ícone do estado atual (é aqui que o avatar do robô pode entrar depois)
void desenharIconeEstado(int x, int y) {
  pushMatrix();
  translate(x, y);
  noFill();
  strokeWeight(4);

  if (falando) {
    // Alto-falante com ondas animadas
    stroke(corAmbar);
    fill(corAmbar);
    beginShape();
    vertex(-30, -8); vertex(-20, -8); vertex(-8, -20);
    vertex(-8, 20); vertex(-20, 8); vertex(-30, 8);
    endShape(CLOSE);
    noFill();
    int ativo = (millis() / 200) % 4;
    for (int i = 1; i <= 3; i++) {
      stroke(i <= ativo ? corAmbar : corFosco);
      arc(-8, 0, 24 * i, 24 * i, -PI / 3, PI / 3);
    }
  } else if (estadoApp == ESCUTANDO) {
    // Anel pulsando
    float pulso = (sin(millis() * 0.008) + 1) * 0.5;
    stroke(corBrasa);
    ellipse(0, 0, 60, 60);
    stroke(corAmbar, 220 - pulso * 160);
    ellipse(0, 0, 60 + pulso * 26, 60 + pulso * 26);
    noStroke();
    fill(corBrasa);
    ellipse(0, 0, 16, 16);
  } else if (estadoApp == ERRO) {
    stroke(corBrasa);
    strokeWeight(6);
    ellipse(0, 0, 60, 60);
    line(-15, -15, 15, 15);
    line(15, -15, -15, 15);
  } else if (estadoApp == SUCESSO) {
    stroke(corAmbar);
    strokeWeight(6);
    ellipse(0, 0, 60, 60);
    line(-15, 0, -5, 15);
    line(-5, 15, 20, -15);
  } else {
    // Espera / processando (relógio)
    stroke(estadoApp == PROCESSANDO ? corLaranja : corAmbar);
    ellipse(0, 0, 60, 60);
    line(0, 0, 0, -25);
    line(0, 0, 15, 0);
    if (estadoApp == PROCESSANDO) arc(0, 0, 74, 74, millis() * 0.005, millis() * 0.005 + HALF_PI);
  }
  popMatrix();
}

void desenharIconeMic(int x, int y, boolean ativo) {
  color c = ativo ? corAmbar : corBrasa;

  noStroke();
  fill(ativo ? color(255, 161, 51, 50) : color(255, 74, 20, 50));
  ellipse(x, y, 60, 60);

  fill(c);
  rect(x - 8, y - 15, 16, 24, 8);
  noFill();
  stroke(c);
  strokeWeight(3);
  arc(x, y, 30, 30, 0, PI);
  line(x, y + 15, x, y + 25);
  line(x - 8, y + 25, x + 8, y + 25);

  if (!ativo) {   // risco diagonal = silenciado
    stroke(corBrasa);
    strokeWeight(4);
    line(x - 20, y + 20, x + 20, y - 20);
  }

  fill(c);
  noStroke();
  textAlign(CENTER, TOP);
  textFont(fontePixelNormal, 12);
  text(!ativo ? "Mudo" : (gravandoAudio ? "Gravando" : "Ativo"), x, y + 35);
  textAlign(LEFT, TOP);
}

void desenharBotoes() {
  noStroke();
  fill(corCreme);
  textFont(fontePixelNormal, 14);
  textAlign(LEFT, TOP);
  text("Serial: " + (porta != null ? "Conectada (" + nomePorta + ")" : "Desativada no modo de teste"), 40, 410);

  textAlign(RIGHT, TOP);
  text("LED: " + (porta != null ? "placa" : "simulado"), W - 100, 410);
  textAlign(LEFT, TOP);
  if (ledLigado) {
    fill(corAmbar, 70);
    ellipse(W - 80, 417, 30, 30);
  }
  fill(ledLigado ? corAmbar : corFosco);
  ellipse(W - 80, 417, 16, 16);

  int y = 440;
  desenharBotao(40, y, 150, 45, "Acender LED", false);
  desenharBotao(210, y, 150, 45, "Apagar LED", false);
  desenharBotao(380, y, 220, 45, micAtivo ? "Silenciar microfone" : "Ativar microfone", !micAtivo);
  desenharBotao(620, y, 190, 45, "Trocar microfone", false);
}

void desenharLogs() {
  textAlign(LEFT, TOP);
  textFont(fontePixelNormal, 16);

  fill(corLaranja);
  text("Voz: " + (micAtivo ? "Microfone ativo: " + nomeMicAtual() : "Microfone silenciado"), 40, 505);

  fill(corClaro);
  text("Ouvi: \"" + encurtar(ultimaFala, 70) + "\"", 40, 535);

  fill(corAmbar);
  text(encurtar(logComando, 78), 40, 565);

  if (porta != null) {
    fill(corCreme);
    text("Placa: " + encurtar(respostaPlaca, 70), 40, 595);
  }
}

void desenharRodape() {
  noStroke();
  fill(corPainel);
  rect(40, 630, W - 80, 80, 12);

  textAlign(LEFT, TOP);
  fill(corLaranja);
  textFont(fontePixelBold, 14);
  text("Comandos de voz disponíveis", 60, 640);

  fill(corAmbar);
  textFont(fontePixelBold, 14);
  text("ACENDER O LED", 60, 665);
  fill(corCreme);
  textFont(fontePixelNormal, 12);
  text("acender / acender led / ligar led...", 60, 685);

  fill(corBrasa);
  textFont(fontePixelBold, 14);
  text("APAGAR O LED", 330, 665);
  fill(corCreme);
  textFont(fontePixelNormal, 12);
  text("apagar led / desligar led...", 330, 685);

  fill(corClaro);
  textFont(fontePixelBold, 14);
  text("EXPRESSÕES", 600, 665);
  fill(corCreme);
  textFont(fontePixelNormal, 12);
  text("raiva / triste / feliz", 600, 685);
}

void desenharBotao(int x, int y, int w, int h, String txt, boolean destaque) {
  boolean hover = sobre(x, y, w, h);

  noStroke();
  fill(hover ? corQuente : (destaque ? corBrasa : corFosco));
  rect(x, y, w, h, 8);

  fill((hover || destaque) ? corFundo : corCreme);   // texto claro sobre marrom, escuro sobre laranja
  textFont(fontePixelNormal, 14);
  textAlign(CENTER, CENTER);
  text(txt, x + w / 2, y + h / 2);
  textAlign(LEFT, TOP);
}

// ===== INTERAÇÃO =====
void mousePressed() {
  if (sobre(40, 135, 220, 40)) {
    thread("escolherPortaModo");
  } else if (sobre(40, 440, 150, 45)) {
    executarComando('L', "LED ligado", "");
  } else if (sobre(210, 440, 150, 45)) {
    executarComando('D', "LED desligado", "");
  } else if (sobre(380, 440, 220, 45)) {
    micAtivo = !micAtivo;
    if (!micAtivo) gravandoAudio = false;   // descarta gravação em andamento
    if (estadoApp != PROCESSANDO) voltarEspera();
  } else if (sobre(620, 440, 190, 45)) {
    trocarMicrofone();
  } else if (sobre(W - 160, 250, 80, 80)) {   // ícone do microfone no painel
    if (!micAtivo) {
      logComando = "Microfone silenciado: clique em Ativar microfone.";
    } else if (gravandoAudio) {
      pararGravacao();
    } else {
      iniciarGravacao();
    }
  }
}
