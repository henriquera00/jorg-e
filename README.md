# JORG-E: robô de mesa com avatar expressivo e comandos de voz

![Status](https://img.shields.io/badge/Status-Em_Desenvolvimento-orange) 
![Arduino](https://img.shields.io/badge/Arduino-ESP32-blue) 
![Processing](https://img.shields.io/badge/Processing-Java-purple) 
![IA](https://img.shields.io/badge/IA-Whisper-green)

O **JORG-E** é um robô de mesa com um rosto animado em um display OLED. Ele é controlado por uma interface em **Processing** que entende comandos falados em português (reconhecimento de voz **local**, com Whisper), responde por voz e se comunica por **serial** com uma placa **ESP32**. A placa controla o display, um LED e sensores (acelerômetro e toque).

## Sumário

- [Funcionalidades](#funcionalidades)
- [Demonstração](#demonstração)
- [Estrutura do repositório](#estrutura-do-repositório)
- [Hardware](#hardware)
- [Protocolo serial: comando, ação e resposta](#protocolo-serial-comando-ação-e-resposta)
- [Comandos de voz](#comandos-de-voz)
- [Reações aos sensores](#reações-aos-sensores)
- [Como executar](#como-executar)
- [Como usar a interface](#como-usar-a-interface)
- [Estados da interface](#estados-da-interface)
- [Tratamento de erros](#tratamento-de-erros)
- [Solução de problemas](#solução-de-problemas)
- [Status do projeto](#status-do-projeto)
- [Tecnologias e referências](#tecnologias-e-referências)
- [Uso de ferramentas de IA](#uso-de-ferramentas-de-ia)
- [Licença](#licença)

## Funcionalidades

- **Reconhecimento de voz offline em português** com Whisper (modelo `small` quantizado), sem depender de internet.
- **Resposta por voz** com o `espeak-ng` (voz `pt-br`). Se ele não estiver disponível, a interface toca um bip.
- **Rosto animado no OLED**: olhos ovais que se movem, piscadas aleatórias e quatro expressões: feliz, raiva, triste e amor (olhos de coração).
- **Controle de componentes** por voz ou por botões: LED e expressões do display.
- **Sensores**: o acelerômetro detecta sacudidas e inclinação, e o sensor de toque detecta carinho. A placa reage sozinha a esses estímulos.
- **Interface retrô laranja** com modo de teste (sem serial), seleção de porta, silenciar/ativar microfone e troca de microfone.
- **Tratamento de erros** em voz, áudio e serial (veja [a seção correspondente](#tratamento-de-erros)).

## Demonstração

### Rosto do JORG-E no display OLED

| Abertura | Feliz | Raiva |
| :---: | :---: | :---: |
| <img src="docs/imagens/abertura-jorg-e.jpg" width="240"> | <img src="docs/imagens/expressao-feliz.jpg" width="240"> | <img src="docs/imagens/expressao-raiva.jpg" width="240"> |

| Triste | Amor (ao tocar no sensor) |
| :---: | :---: |
| <img src="docs/imagens/expressao-triste.jpg" width="240"> | <img src="docs/imagens/expressao-amor.jpg" width="240"> |

### Montagem

![Montagem completa do JORG-E](docs/imagens/montagem-geral.jpg)

![Detalhe da montagem](docs/imagens/montagem-detalhe.jpg)

### Interface em Processing

![Interface em Processing](docs/imagens/interface-processing.png)

## Estrutura do repositório

```
jorg-e/
├── firmware/
│   └── jorg_e_esp32/
│       └── jorg_e_esp32.ino        # firmware da ESP32 (C++ / Arduino IDE)
├── processing/
│   └── jorge_interface/
│       ├── jorge_interface.pde     # interface (Processing 4, Java)
│       ├── code/                   # bibliotecas Java (whisper-jni)
│       └── data/                   # modelo Whisper (não versionado, veja o LEIA-ME.txt)
├── LICENSE
└── README.md
```

## Hardware

### Componentes

- 1x ESP32 DevKit V1
- 1x display OLED 0,96" SSD1306 128x64 (I2C)
- 1x acelerômetro ADXL345 (I2C)
- 1x módulo sensor de toque TTP223
- 1x LED + resistor de 220 Ω a 330 Ω
- Protoboard e jumpers

### Esquema de ligação

| Componente | Pino do componente | Pino da ESP32 |
| --- | --- | --- |
| **OLED e ADXL345** (barramento I2C compartilhado) | SDA | GPIO 21 |
| | SCL | GPIO 22 |
| | VCC | 3,3 V |
| | GND | GND |
| **ADXL345** (extra) | CS | 3,3 V (necessário para o modo I2C) |
| | SDO | GND (endereço 0x53) |
| **LED** | Anodo (+) | GPIO 5 (via resistor) |
| | Catodo (−) | GND |
| **Sensor de toque** | VCC | 3,3 V |
| | GND | GND |
| | SIG (I/O) | GPIO 4 |

O OLED usa o endereço I2C `0x3C`.

## Protocolo serial: comando, ação e resposta

Comunicação serial USB a **9600 baud**. Cada comando enviado pelo PC é **um caractere**. A placa responde com uma linha de texto terminada em `\n`.

| Comando | Ação na placa | Resposta da placa |
| --- | --- | --- |
| `R` | Expressão de **raiva** por 3 s (olhos com pálpebras inclinadas, boca reta, tremor) | `OK: Expressao Raiva` |
| `T` | Expressão **triste** por 3 s | `OK: Expressao Triste` |
| `F` | Expressão **feliz** (padrão) | `OK: Expressao Feliz` |
| `A` | Expressão de **amor** (olhos de coração) por 3 s | `OK: Expressao Amor` |
| `L` | **Liga** o LED | `LED_LIGADO` |
| `D` | **Desliga** o LED | `LED_DESLIGADO` |
| `\n` ou `\r` | Ignorado | (nenhuma) |
| qualquer outro | **Comando inválido**: o LED pisca 3 vezes e depois volta ao estado anterior | `ERRO: Comando desconhecido (x)` |

Depois de 3 s, qualquer expressão volta sozinha para a feliz.

**Mensagens espontâneas da placa:**

| Mensagem | Quando |
| --- | --- |
| `Sistema Iniciado. Aguardando comandos...` | Ao ligar |
| `EVENTO:SACUDIDO` | Acelerômetro detectou sacudida |
| `EVENTO_CABECA_BAIXO` | Placa virada de cabeça para baixo |
| `EVENTO:CARINHO` | Sensor de toque acionado |
| `Falha no OLED` / `Falha no ADXL345.` | Display ou acelerômetro não encontrado na inicialização |

Dá para testar o protocolo sem o Processing: abra o **Monitor Serial** da Arduino IDE (9600 baud) e digite `R`, `T`, `F`, `A`, `L`, `D` ou qualquer outro caractere para ver o tratamento de erro.

## Comandos de voz

O interpretador normaliza o texto (minúsculas, sem acentos) e procura palavras-chave.

| Ação | Exemplos de fala | Comando enviado | Resposta falada |
| --- | --- | --- | --- |
| Ligar o LED | "acender o led", "ligar a luz", "ligar" | `L` | "LED ligado" |
| Desligar o LED | "apagar o led", "desligar a luz", "desligar" | `D` | "LED desligado" |
| Expressão de raiva | "ficar com raiva", "ficar bravo" | `R` | "Fiquei com raiva" |
| Expressão triste | "ficar triste" | `T` | "Fiquei triste" |
| Expressão feliz | "ficar feliz", "ficar alegre" | `F` | "Fiquei feliz" |
| Frase desconhecida | qualquer outra | nenhum | "Não entendi. Pode repetir?" |

A expressão de amor é acionada pelo sensor de toque (veja abaixo).

## Reações aos sensores

A placa reage sozinha, sem depender do PC:

| Estímulo | Sensor | Reação |
| --- | --- | --- |
| Sacudir o robô (aceleração total maior que 16 m/s²) | ADXL345 | Expressão de **raiva** |
| Virar de cabeça para baixo (eixo Z menor que −7,5 m/s²) | ADXL345 | Expressão **triste** |
| Tocar no sensor (carinho) | TTP223 | Olhos de **coração** enquanto estiver tocando, mais 0,5 s |

Os limiares foram ajustados empiricamente e dependem de como o acelerômetro está fixado.

## Como executar

### 1. Firmware (ESP32)

1. Instale a **Arduino IDE** e o pacote de placas **ESP32** (testado com o pacote 3.3.12).
2. No Gerenciador de Bibliotecas, instale: `Adafruit SSD1306`, `Adafruit GFX Library`, `Adafruit ADXL345` e `Adafruit Unified Sensor`.
3. Abra `firmware/jorg_e_esp32/jorg_e_esp32.ino`.
4. Selecione a placa **DOIT ESP32 DEVKIT V1** e a porta correta.
5. Faça o upload. O display mostra "JORG-E" e, em seguida, o rosto.

> Durante a inicialização, não encoste no sensor de toque: o firmware calibra o estado de repouso nesse momento.

### 2. Interface (Processing 4)

1. Instale o [Processing 4](https://processing.org/).
2. Na pasta do sketch, crie a pasta `code/` e coloque nela o `whisper-jni-1.7.1.jar`.
3. Crie a pasta `data/` e coloque nela o modelo `ggml-small-q5_1.bin`, baixado de
   <https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin>
   (o arquivo tem esse nome exato e não é versionado por ser grande).
4. Instale o `espeak-ng` para a resposta por voz:
   - Arch / CachyOS: `sudo pacman -S espeak-ng`
   - Debian / Ubuntu: `sudo apt install espeak-ng`
5. **Linux:** dê permissão de acesso à porta serial e reinicie a sessão:
   - Arch / CachyOS: `sudo usermod -aG uucp $USER`
   - Debian / Ubuntu: `sudo usermod -aG dialout $USER`
6. Abra `jorge_interface.pde` no Processing e clique em **Run**.

## Como usar a interface

1. Aguarde a mensagem **"Aguardando instruções"**. No início aparece "Carregando IA de voz...", que leva alguns segundos.
2. A interface abre em **modo de teste**: o reconhecimento de voz funciona, mas nada é enviado à serial e o LED é simulado na tela.
3. Para conectar a placa, clique em **Escolher porta / modo** e selecione a porta da ESP32. Feche antes o Monitor Serial da Arduino IDE, porque só um programa usa a porta por vez. Para voltar ao modo de teste, escolha "Modo de teste (sem serial)".
4. Clique no **ícone do microfone** no painel, fale o comando e clique de novo para terminar. A gravação também para sozinha depois de 10 s.
5. **Silenciar/Ativar microfone** bloqueia a captura de voz. **Trocar microfone** alterna entre os dispositivos de áudio disponíveis.
6. Os botões **Acender LED** e **Apagar LED** enviam o comando sem passar pela voz.
7. A tela mostra o estado atual, a transcrição ("Ouvi"), o comando interpretado e, no modo serial, a última resposta da placa. O LED da tela só acende quando a placa confirma.

## Estados da interface

| Estado | Significado | Indicação visual |
| --- | --- | --- |
| Espera | Aguardando instruções | Relógio |
| Ouvindo | Gravando a fala | Anel pulsante; microfone marcado como "Gravando" |
| Processando | Whisper transcrevendo | Relógio com arco girando |
| Falando | Respondendo por voz | Alto-falante com ondas animadas |
| Comando reconhecido | Comando válido executado | Marca de verificação |
| Não reconhecido / erro | Frase desconhecida ou falha | X |
| Microfone silenciado | Captura bloqueada | Ícone riscado e texto "Mudo" |

## Tratamento de erros

| Situação | Comportamento |
| --- | --- |
| Silêncio na gravação | "Silêncio detectado": o Whisper nem é chamado |
| Fala curta demais | "Áudio muito curto" |
| Nada transcrito | "Nada foi ouvido" |
| Frase sem comando válido | "Instrução não reconhecida" e resposta falada |
| Modelo Whisper ausente ou falha ao carregar | Mensagem explicando o que fazer |
| Microfone ausente ou falha de áudio | "Microfone não encontrado" / "Falha no áudio" |
| Falha ao abrir ou escrever na porta serial | "Falha ao enviar à placa", com instrução para conferir o cabo |
| Comando inválido na placa | `ERRO: Comando desconhecido (x)` e o LED pisca 3 vezes |
| `espeak-ng` indisponível | A resposta por voz é substituída por um bip |

## Solução de problemas

- **Só toca um bip, sem voz:** o `espeak-ng` não foi encontrado. Teste no terminal com `espeak-ng -v pt-br "teste"`. Se o Processing estiver instalado como Flatpak, ele fica isolado do sistema e não enxerga o comando instalado.
- **"Não foi possível abrir a porta":** feche o Monitor Serial da Arduino IDE e confira a permissão do grupo (`uucp` ou `dialout`).
- **"Modelo de voz não encontrado":** confira se `ggml-small-q5_1.bin` está na pasta `data/` do sketch.
- **O reconhecimento erra muito:** fale perto do microfone, use **Trocar microfone** para escolher outro dispositivo e reduza o ruído ambiente.
- **A placa reinicia ao conectar:** é normal na ESP32, porque abrir a porta serial reinicia a placa. Espere o rosto aparecer antes de falar.

## Status do projeto

- [x] Firmware com LED, display OLED, acelerômetro e sensor de toque
- [x] Protocolo serial com resposta e tratamento de comando inválido
- [x] Reconhecimento de voz em português (offline) e interpretação de comandos
- [x] Resposta por voz
- [x] Interface com modo de teste, seleção de porta, mudo e troca de microfone
- [x] Avatar do robô desenhado em Processing com os estados animados (Ainda não testado, por isso não colocado em produção)
- [ ] Entrada/sensor analógico (ex.: LDR ou potenciômetro) com comando de voz de leitura
- [ ] Timeout de resposta e tratamento de desconexão da placa
- [ ] Registro de testes de reconhecimento (10 tentativas) e roteiro de testes

## Tecnologias e referências

**Firmware**

- [Arduino IDE](https://www.arduino.cc/en/software) e pacote ESP32 da Espressif
- [Adafruit SSD1306](https://github.com/adafruit/Adafruit_SSD1306) e [Adafruit GFX](https://github.com/adafruit/Adafruit-GFX-Library): controle do display OLED
- [Adafruit ADXL345](https://github.com/adafruit/Adafruit_ADXL345) e [Adafruit Unified Sensor](https://github.com/adafruit/Adafruit_Sensor): acelerômetro

**Interface**

- [Processing 4](https://processing.org/) (Java), com a biblioteca `processing.serial` e `javax.sound.sampled` para captura de áudio
- [Whisper](https://github.com/openai/whisper) (OpenAI): modelo de reconhecimento de fala
- [whisper.cpp](https://github.com/ggerganov/whisper.cpp) (Georgi Gerganov): implementação em C/C++ e modelo `ggml-small-q5_1` ([Hugging Face](https://huggingface.co/ggerganov/whisper.cpp))
- [whisper-jni](https://github.com/GiviMAD/whisper-jni) (GiviMAD): ponte entre o whisper.cpp e o Java
- [espeak-ng](https://github.com/espeak-ng/espeak-ng): síntese de voz

## Uso de ferramentas de IA

- **Claude (Anthropic)** e **DeepSeek**, como assistentes de programação, auxiliando em: integração dos comandos seriais; revisão e correção da interface em Processing (estados, mudo, seleção de porta, detecção de silêncio, resposta por voz).
- **Whisper (OpenAI)** é usado como componente do sistema (reconhecimento de fala executado localmente), não como ferramenta de desenvolvimento.

O sistema foi montado e testado no hardware pelo autor, que é responsável por todo o conteúdo entregue.

## Licença

Distribuído sob a licença **GPL-3.0**. Veja o arquivo [LICENSE](LICENSE).
