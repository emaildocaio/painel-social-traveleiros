# Base de conhecimento de conteúdo — Traveleiros (Facebook)

> **Etapa A — Diagnóstico (só leitura).** Feito em 18/11/2026. Nada foi alterado no banco, nas Edge Functions, no cron nem no app da Meta. Todas as chamadas à Meta foram de leitura e feitas pelo lado do servidor (o token nunca saiu do banco).
> Fonte: pipeline de referência do Pedro Emanuel (no SSD), banco ao vivo (`zgpolatyyqxhdwborkbh`), token da Traveleiros e os três documentos do Hey Ninja.

---

## 1. Resumo para leigo

A ideia é transformar cada publicação da **página do Facebook da Traveleiros** numa ficha organizada: os números (reproduções, tempo assistido, reações…), a legenda e — para os vídeos — a transcrição do áudio com marca de tempo, quem fala em cada trecho e o nome de quem fala. Isso vira a base para analisar o que funciona e sugerir novos conteúdos.

Boas notícias desta etapa: **o pipeline do Pedro Emanuel serve** (ele roda no seu Mac, não custa API, e já faz transcrição + diarização + identificação); **o token da Traveleiros funciona**; **dá para baixar o vídeo** (a Meta entrega o link do arquivo); e **os números dos Reels vêm sem precisar mexer no app da Meta** — ao contrário do que o diagnóstico temia.

O ponto que **precisa da sua decisão**: a página do Facebook tem **dois tipos bem diferentes de vídeo**. Uns poucos "nativos" e longos (PAPAICAST etc., ~49 no banco) e **centenas de Reels curtos**, muitos espelhados do Instagram, com uma enxurrada recente (só em 16–18/11 entraram dezenas). Transcrever tudo é possível e barato em dinheiro, mas muda bastante o tempo de processamento e o quanto vai cair como "só música". Por isso a Etapa A termina te pedindo para escolher o alcance (seção 10).

---

## 2. O pipeline de referência (Pedro Emanuel / Vasco TV)

Lido na íntegra em `/Volumes/Extreme SSD/AI-Projects/Soccer Bureau/pipeline-coletivas-pedro-emanuel/` (`PLANO.md`, `progress.md`, `src/catalogo.py`). Hoje ele está na **Fase 1 (catálogo)**: o código de catálogo existe; o de transcrição (`src/rodar.py`) ainda não foi escrito, mas o **desenho completo está aprovado por você em 18/11/2026**. É esse desenho que vamos copiar.

### 2.1 Passos (por vídeo)
1. **Baixar** o áudio original (no caso dele, `yt-dlp -f bestaudio`; pula se já existe).
2. **Converter** em memória para 16 kHz mono com `ffmpeg` (formato que os modelos esperam; não guarda WAV, pra poupar disco).
3. **Transcrever** com marca de tempo por palavra.
4. **Diarizar** (separar por voz): rótulos `SPEAKER_00`, `SPEAKER_01`…
5. **Juntar**: cada palavra recebe o falante cujo trecho mais se sobrepõe no tempo; palavras seguidas do mesmo falante viram um **segmento** (início, fim, texto).
6. **Identificar**: semelhança de voz (embedding) contra um perfil de referência + pistas do texto. **Nunca inventa nome**; sem correspondência confiável → "não identificado N".
7. **Gravar** `saida/<data>_<id>/transcricao.json`, `transcricao.md` e `metadados.json` (modelos, versões, limiar, tempo de cada passo).

Um único comando (`src/rodar.py`) faz catálogo → download → processamento de forma **incremental** (o que já tem os três arquivos de saída é pulado); uma falha vai para `falhas.csv` e o lote segue.

### 2.2 Modelos e ferramentas

| Etapa | Ferramenta/modelo | Plano B |
|---|---|---|
| Transcrição | **mlx-whisper 0.4.3 + Whisper large-v3** (roda no chip do Mac via MLX), idioma fixo `pt`, tempo por palavra | **faster-whisper 1.2.1** na CPU (2–4× mais lento); `large-v3-turbo` só para comparar velocidade |
| Diarização | **pyannote.audio 4.1.0**, modelo `speaker-diarization-community-1` | `speaker-diarization-3.1`; em último caso SpeechBrain ECAPA |
| Quem é quem | **Embeddings do pyannote** + semelhança de cosseno contra o perfil da pessoa; pistas de texto para convidados | Embeddings SpeechBrain ECAPA (não exigem token) |
| Juntar texto+falante | Código próprio (sobreposição no tempo) — evita WhisperX, que vai mal no Mac | — |

### 2.3 Onde roda e quanto custa
- **Roda localmente** no Mac M3 Pro (Apple Silicon, 18 GB), Python 3.12, `ffmpeg` 7.1, **venv no SSD**. **Não roda em Edge Function do Supabase** (Whisper/pyannote precisam de tempo e memória que a função não tem).
- **Custo de API: zero.** O custo é tempo de processamento e disco. Estimativa do plano dele (a medir): 4–8 min de transcrição + 1–3 min de diarização por coletiva de 30 min. Modelos baixam uma vez (~3 GB Whisper + ~30 MB pyannote).
- **LGPD:** o projeto dele fica **fora do Google Drive** de propósito, porque áudio e **perfil de voz são dado biométrico** e não podem ir para serviço externo. Perfis de voz e áudios **nunca entram no git**. (Isto vira uma decisão para o nosso caso — seção 10.)
- O `pyannote` exige **conta no Hugging Face + aceite dos termos + token Read** (passo manual do Caio). O modelo baixa uma vez e roda no Mac; **nenhum áudio vai para o Hugging Face**.

### 2.4 O que muda para a Traveleiros
Igual em tudo, menos a **origem** e os **metadados**: em vez de `yt-dlp` no YouTube, baixamos pelo **link `source` da Graph API do Facebook**; a legenda e os indicadores vêm da Graph; o conteúdo é viagem (não futebol). O resto — modelos, ambiente, formato de saída, filosofia de identificação — é o mesmo.

---

## 3. O que já existe no banco (Traveleiros)

Projeto `zgpolatyyqxhdwborkbh`. Conta `traveleiros` (`id e293a796-…`, workspace `1400f496-…`, página FB `384848378038956`), conexão **`conectado`**, com `page_token` válido. Há também a conta `demo` (fictícia, conexão `revogado`, 280 posts) — **fora de tudo**.

**Publicações da Traveleiros no banco hoje:**

| Rede | Tipo | Qtde | Período | Observação |
|---|---|---|---|---|
| Facebook | VIDEO (added_video) | **49** | 24/12/2025 → **22/09/2026** | **49/49 com `alcance = 0`** (bug 3.1 do diagnóstico); 49/49 com legenda |
| Facebook | CAROUSEL_ALBUM | 5 | 25/01 → 14/09/2026 | com legenda |
| Facebook | IMAGE | 1 | 03/11/2026 | **sem legenda** |
| Instagram | (797 Reels, 224 álbum, 210 imagem, 51 vídeo feed) | 1.282 | 2017 → 17/11/2026 | fora do escopo desta fase (foco é o Facebook) |

- **Facebook: 55 publicações no banco**, a mais recente de vídeo é **22/09/2026** — quase 2 meses atrás. Ou seja, **o que a página publicou depois de setembro não está sendo capturado** (ver seção 4).
- Os 49 vídeos duram de ~4 s a ~178 s (PAPAICAST ~3 min; muitos clipes curtos).
- A tabela `social_posts` **não tem** coluna de duração do vídeo nem de link do arquivo; o `insights` (jsonb) hoje não guarda as métricas de Reel. A chave primária ainda é `(rede, post_id)` **sem `conta_id`** (troca prevista para a Fase 2 do Hey Ninja).

---

## 4. Testes reais na Meta (token da Traveleiros)

Cada fato do diagnóstico foi conferido com uma chamada real (Graph v23.0). Resultado:

| O que testei | Resultado | Conclusão |
|---|---|---|
| Token / página | `200` — "Traveleiros", **32.616 seguidores** | Token válido e funcional |
| `GET /{page}/posts` | Vídeos **param em 22/09/2026** (último vídeo); só a foto de 03/11 veio depois | **Confirma:** `/posts` perde os Reels novos |
| `GET /{page}/video_reels` | Reels nativos, o mais novo é **21/09/2026** | Pega os Reels "nativos", mas **não** a enxurrada recente |
| `GET /{page}/videos` | Vídeos **até hoje (18/11/2026)**, com enxurrada em 16–18/11 | **É o endpoint-mestre** (tem tudo); provável espelho dos Reels do Instagram |
| `GET /{video-id}/video_insights` | `200` **sem** `pages_manage_engagement`: `blue_reels_play_count`=16.250, `fb_reels_total_plays`=16.913, `post_video_avg_time_watched`, `post_video_view_time`, `post_video_likes_by_reaction_type` ({LIKE:149, LOVE:6}), `post_video_social_actions` ({COMMENT:5}) | **As métricas de Reel vêm sem mexer no app da Meta.** Os escopos atuais bastam |
| `GET /{video-id}?fields=source` | `200` — devolve um **`.mp4` baixável** (CDN `fbcdn.net`), com expiração (`oe=…`, asset "57 dias") | **Dá para baixar o vídeo.** O link **expira** → baixar logo após pedir |
| `limit=100` em `/videos` | `500` **code 1** "Please reduce the amount of data…" | **Confirma:** usar lote pequeno (`limit=25/50`) e cair pela metade no erro |
| Alcance | Os 49 vídeos têm `alcance=0` gravado | Gravar `0` como ausente (`null`) — **precisa da sua permissão** para recalcular |

> **Atenção ao id do vídeo:** o `post_id` que está no banco (`{page}_{objeto}`) **não** é o id do vídeo. O id do vídeo (ex.: `1104916478737807`) vem dos `attachments` do post (`target.id`) ou das listas `/videos` e `/video_reels`. É esse id que serve para `video_insights` e `source`.

---

## 5. Inventário

**Preciso (do banco):** Facebook = **55 publicações** (49 vídeos, 5 álbuns, 1 imagem). Instagram = 1.282 (fora do escopo).

**Estimativa (da Meta, a fechar na Etapa C):** o endpoint `/videos` tem **muito mais** que 49 vídeos e chega até hoje. A densidade mostra duas populações:
- **Vídeos "nativos"** (feed/Reels nativos): cadência de ~2–3 por semana (os 25 Reels mais recentes do `/video_reels` cobrem 30/07→21/09). São os ~49–80 do tipo PAPAICAST/pós-viagem.
- **Reels curtos espelhados do Instagram:** centenas, com uma **enxurrada recente** (25 vídeos só entre 16 e 18/11). A conta tem 797 Reels no Instagram; se a maioria é espelhada no Facebook, o acervo de vídeo do Facebook fica na casa das **centenas (algo entre ~300 e ~800)**.

**Por que não fecho o número exato agora:** contar exige **paginar os endpoints inteiros e remover repetidos** — que é justamente a coleta da Etapa C. O `summary=total_count` **não é aceito** nesses endpoints (testado: `#100 Unknown summary field`). O número exato, com duração total em horas e quantos têm `source`, é a **primeira entrega da Etapa C**.

**Duração/horas:** os vídeos são curtos. Supondo ~400–800 vídeos com média de ~40 s, dá **~4,5 a ~9 horas de áudio** no total — ordem de grandeza, a confirmar.

---

## 6. Modelo de dados proposto

**Princípio (igual ao Hey Ninja):** reaproveitar antes de criar. Indicadores e legenda continuam em `social_posts`/`social_metricas_diarias`; as tabelas novas (prefixo `hn_`) são só para o que não existe: mídia, transcrição, segmentos, falantes e a fila. Tudo herda o isolamento por workspace (RLS) que a Fase 1 já criou. **Nada que comece com `escritorio_` é tocado** (é outro projeto no mesmo banco).

```mermaid
erDiagram
    hn_workspaces ||--o{ social_contas : "possui"
    social_contas ||--o{ social_posts : "publica"
    social_posts  ||--o| hn_midia : "tem (se vídeo)"
    hn_midia      ||--o| hn_fila_processamento : "é processada por"
    hn_midia      ||--o| hn_transcricoes : "gera"
    hn_transcricoes ||--o{ hn_segmentos : "tem"
    hn_falantes   ||--o{ hn_segmentos : "fala em"
    hn_workspaces ||--o{ hn_falantes : "tem"
```

**Tabelas novas (rascunho da Etapa B):**

| Tabela | Para quê | Colunas principais |
|---|---|---|
| `hn_midia` | Um registro por vídeo da página | `id`, `conta_id`, `post_id`, `rede`, `video_id` (id do vídeo na Meta), `duracao_s`, `permalink`, `tamanho_bytes`, `baixado_em`, `apagado_em` (o arquivo é apagado após processar) |
| `hn_fila_processamento` | A fila, para parar e retomar | `midia_id`, `status` (`pendente→baixado→transcrito→diarizado→identificado→concluido`, + `erro`, `sem_fala`), `prioridade`, `tentativas`, `erro`, `iniciado_em`, `finalizado_em` |
| `hn_transcricoes` | Uma por vídeo | `id`, `midia_id`, `modelo`, `versao`, `idioma`, `texto_completo`, `classe` (`fala`/`so_musica`/`sem_fala`), `confianca_media`, `metadados` (jsonb: versões, limiar, tempos), `criado_em` |
| `hn_segmentos` | Muitos por transcrição — a **"régua" de tempo** (para a Fase 1 alinhar cenas) | `id`, `transcricao_id`, `ordem`, `inicio_s`, `fim_s`, `texto`, `falante_id` (nulo se desconhecido), `rotulo` (`SPEAKER_00`/nome/`desconhecido_N`), `confianca` |
| `hn_falantes` | Nome das vozes, por workspace | `id`, `workspace_id`, `nome`, `tipo` (`apresentador`/`convidado`/`desconhecido`), `ref_voz_local` (ponteiro para o perfil de voz, **guardado no Mac**, não o embedding em si), `criado_em` |

**Colunas novas de indicadores** (em `social_posts`, já que `insights` é jsonb e pode guardar o resto): `reproducoes` (de `fb_reels_total_plays`), `tempo_medio_ms`, `tempo_total_ms`; reusar `curtidas`/`comentarios`/`compartilhamentos`. **Alcance de Reel** não existe mais no nível de post → fica `null` (gravar `0` como `null`, com sua permissão). O gráfico de retenção (`post_video_retention_graph`) vai no `insights` jsonb.

**Nota de segmentos (Fase 1):** `inicio_s`/`fim_s` são a régua comum. Na Fase 1, as cenas do vídeo (cortes, quadros-chave) serão alinhadas aos mesmos segundos, então texto, fala e cena ficam no mesmo relógio.

---

## 7. Onde o pipeline vai rodar

**Igual ao do Pedro Emanuel: localmente, no seu Mac**, com venv próprio no SSD, em `/Volumes/Extreme SSD/AI-Projects/painel-social-traveleiros/pipeline-conteudo/` (a confirmar o caminho). O Supabase entra só nas pontas:
1. **Ler** a fila e os links (`source`) via a Edge Function `social-coleta` (ou um script com o service role).
2. **Gravar** de volta transcrição, segmentos e falantes, por um script carregador que usa o service role.

A transcrição e a diarização **não** rodam em Edge Function (limite de tempo/memória). A coleta de indicadores e legenda, essa sim, continua na `social-coleta` (Etapa C), para as atualizações diárias seguirem automáticas.

---

## 8. Estimativa de tempo e custo

- **Custo de API/dinheiro: ~R$ 0.** Graph API de leitura é grátis; download é grátis; Whisper e pyannote rodam no Mac (grátis). O único custo recorrente seria **armazenar vídeo no Supabase Storage**, que o padrão **evita** (apaga o vídeo após processar) — e que **exige sua permissão** se um dia quisermos guardar.
- **Tempo de processamento (estimativa, a medir no piloto da Etapa D):** vídeos curtos; no M3 com mlx-whisper large-v3 a transcrição costuma rodar a uma fração do tempo real. Para ~4,5–9 h de áudio, algo como **~2 a ~6 h de máquina** no total (transcrição + diarização), rodável em blocos, retomável pela fila.
- **Disco:** áudio dos Reels é pequeno (~0,5–1 MB/min) → **poucos GB**; os `.mp4` baixados são apagados após processar. Modelos ~3 GB (uma vez).
- **Teto para aprovar (seção 10):** como não há custo de API, o "custo" que você aprova na Etapa A é na prática **tempo de máquina + decisão de escopo**, não dinheiro.

---

## 9. Riscos

| Risco | Impacto | Mitigação |
|---|---|---|
| **Link `source` expira** | Download falha se demorar | Baixar logo após pedir o link (como o diagnóstico já alertava) |
| **Janela de 2 anos da Meta** | Vídeos antigos somem | Processar do mais recente para o mais antigo (a Etapa E já faz isso) |
| **Code 1 "reduce the amount of data"** | Coleta trava em lote grande | Lote `≤ 25–50` e cair pela metade no erro (a `social-coleta` já tem essa lógica) |
| **Whisper "alucina" em música/silêncio** | Transcrição inventada | Cortar trechos sem voz antes; marcar `so_musica`/`sem_fala` em vez de gravar texto falso |
| **Voz do(a) apresentador(a) confundida** | Nome errado contamina a análise | Limiar de confiança; sem correspondência → `desconhecido_N`; **nunca chutar nome** |
| **Dado biométrico (perfil de voz) na nuvem** | Risco LGPD | Guardar perfis de voz **no Mac** (como o pipeline de referência); no banco só o **nome** e um ponteiro — **decisão sua** (seção 10) |
| **Escopo "tudo"** inclui centenas de Reels de música | Muito "sem_fala", mais tempo | Decidir o alcance com você antes do lote (seção 10) |
| **`alcance=0` histórico** | Painel mostra alcance falso | Recalcular `0→null` **com sua permissão** |
| **Reels novos não entram** (desde 22/09) | Base desatualizada | Etapa C troca `/posts` por `/videos` (+ `/video_reels`), com dedup |

---

## 10. O que falta você (Caio) decidir

1. **Escopo dos vídeos.** Transcrever **(a)** só os vídeos "nativos"/longos (~49 + os nativos que faltam), **(b)** **tudo** o que o `/videos` traz (centenas, incluindo Reels curtos e de música), ou **(c)** um corte (ex.: tudo com legenda e ≥ 10 s). Recomendo começar por **(a)** no piloto e decidir (b)/(c) depois de ver a qualidade.
2. **Perfil de voz (biometria).** Guardar os perfis de voz **só no seu Mac** (padrão, mais seguro para LGPD) ou **cifrados no Supabase** (mais prático entre máquinas, mas é dado biométrico na nuvem)? Recomendo **no Mac**.
3. **Apresentadores.** Confirmo que os apresentadores a reconhecer são **Renan e Laís**? Como ainda não há amostras de voz, na Etapa D eu te mostro 3–5 trechos limpos e **você diz quem é** antes de eu cadastrar a referência.
4. **Alcance histórico.** Autoriza, na Etapa B/C, recalcular `alcance 0 → null` nos 49 vídeos do Facebook (corrige o painel; mexe em dado existente)?
5. **Guardar vídeo?** Confirmo o padrão **apagar o `.mp4` após processar** (sem custo de Storage), certo?
6. **Token do Hugging Face.** Quando chegarmos à Etapa D, você cria conta/aceita os termos do `pyannote/speaker-diarization-community-1` e gera um token Read (passo manual seu; nenhum áudio vai para lá).

---

## 11. Sugestões para depois

- Guardar o **gráfico de retenção** (`post_video_retention_graph`) por vídeo e cruzar com os primeiros segundos da fala (já cabe no `insights` jsonb).
- Reaproveitar a mesma estrutura para transcrever os **Reels do Instagram** (797) numa fase futura — a modelagem já é agnóstica de rede.
- "Dica de vocabulário" para o Whisper (nomes de lugares/pessoas recorrentes) para reduzir erros de nomes próprios.

---

## Provas desta etapa (consultas e chamadas reais)

- **Pipeline de referência:** `/Volumes/Extreme SSD/AI-Projects/Soccer Bureau/pipeline-coletivas-pedro-emanuel/PLANO.md` e `src/catalogo.py` (lidos na íntegra).
- **Banco:** `social_posts` da Traveleiros por tipo/período; 49 vídeos FB, 49 com `alcance=0`, último 22/09/2026; esquema real de `social_posts` sem coluna de duração/arquivo; PK ainda `(rede, post_id)`.
- **Meta (leitura, via pg_net, token no servidor):** `/{page}` 200 (32.616 seguidores); `/posts` para em 22/09; `/videos` até 18/11; `/video_reels` até 21/09; `video_insights` 200 **sem** `pages_manage_engagement` (reproduções/tempo/reações); `source` devolve `.mp4` baixável; `limit=100` → code 1.
