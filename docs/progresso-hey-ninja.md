# Hey Ninja — Progresso

> Leia este arquivo no início de cada sessão. Arquitetura e plano: `docs/arquitetura-hey-ninja.md`.
> Trabalho na branch `hey-ninja` (nada publicado na `main`).

## Estado atual

| Item | Valor |
|---|---|
| Fase | **1 — Banco multi-criador concluído, aguardando aprovação do Caio** |
| Migrations Hey Ninja aplicadas | `hn_01_backup`, `hn_02_workspaces`, `hn_03_contas_workspace`, `hn_04_rls_feed`, `hn_05_backup_pk` (arquivos em `supabase/migrations/`, mesmos números de versão do Supabase) |
| `social-meta-oauth` publicada | v8 — sem mudança (código publicado trazido para o repo no commit `1775fd5`) |
| `social-coleta` publicada | v10 — sem mudança |
| Jobs pg_cron | inalterados (`social-coleta-diaria`, `social-coleta-stories`, `social-backfill`) |
| Painel em produção | inalterado, segue no `social_feed(senha)` |
| Advisors segurança | 3 WARN pré-existentes (`pg_net` no public; `social_feed` anon/authenticated — some na Fase 4); INFO 11 → 4 |
| Advisors performance | só INFO: 5 "índice não usado" (índices novos de chave estrangeira, mantidos de propósito) + config do Auth |

## Fase 0 — 09/10/2026
- Diagnóstico e `docs/arquitetura-hey-ninja.md`. Nada alterado.

## Fase 1 — 09/10/2026
- Backup de todas as `social_*` em `backup_20261009` (contagens conferidas = produção).
- Novas tabelas: `hn_workspaces`, `hn_membros`, `hn_planos_assinatura` (placeholder), `hn_convites`, `hn_admins_plataforma`.
- Schema privado `hn_private` com `eh_admin()`, `meus_workspaces()`, `minhas_contas()`, `status_conexao()`, `bloco_rede()` e o gatilho `ao_criar_usuario` em `auth.users`:
  - e-mail com convite pendente → vira membro/admin;
  - sem convite → ganha workspace próprio (dono) + plano `gratis/trial`.
- `social_contas.workspace_id` (not null). Workspaces: `traveleiros` (plano interno/ativo) e `demo` (sem membros, a remover).
- Convite pendente: `emaildocaio@gmail.com` → dono da Traveleiros + admin da plataforma no 1º login. Nenhum e-mail enviado.
- Bloqueio: índices únicos parciais em `social_conexoes (ig_user_id)` e `(fb_page_id)` para conexões não revogadas.
- Índices únicos `(conta_id, rede, post_id)` e `(conta_id, story_id)` criados ao lado das PKs antigas (troca de PK na Fase 2, ordem em `arquitetura §8`).
- RLS de leitura por membro em todas as tabelas de dados; `authenticated` só lê; `anon` nada. `social_contas.painel_chave_hash` fora do grant.
- `public.hn_feed(p_conta)` — SECURITY INVOKER, mesmo JSON do `social_feed` + `contas` + `conexao.provedor/ultimo_erro`.
- Teste: `supabase/tests/isolamento_rls.sql` → 0 falhas (A só vê A, B só vê B, admin vê tudo, anon nada, tokens/config/hash inacessíveis, escrita negada, convite do Caio vira dono + admin, feed do Caio = 1.263 posts IG + 48 FB). O teste se desfaz sozinho.
- API real (chave publicável): anon recebe 401 em `social_posts`, `hn_workspaces` e `hn_feed`; `social_feed` com senha errada segue respondendo `unauthorized` (painel atual intacto); site 200.

## Base de conhecimento (conteúdo dos vídeos) — Etapa A, 18/11/2026

Doc: `docs/base-conhecimento-traveleiros.md`. Branch `hey-ninja`. Nada alterado (só leitura).

- **Pipeline de referência:** coletivas do Pedro Emanuel em `/Volumes/Extreme SSD/AI-Projects/Soccer Bureau/pipeline-coletivas-pedro-emanuel/`. Local, no Mac M3, venv no SSD; mlx-whisper large-v3 + pyannote 4.1.0 (community-1) + embeddings pyannote; saída JSON/MD/metadados; incremental. Custo de API zero. Hoje em Fase 1 (só `catalogo.py`); desenho completo e aprovado em `PLANO.md`.
- **Meta (testado com token da Traveleiros, leitura):** `/posts` perde Reels novos (vídeos param em 22/09); `/videos` traz tudo até hoje (endpoint-mestre); `video_insights` funciona **sem `pages_manage_engagement`**; `source` devolve `.mp4` baixável (expira); `limit=100` → code 1. Alcance dos 49 vídeos FB gravado como `0` (bug 3.1).
- **Banco:** FB = 55 publicações (49 vídeos, 5 álbuns, 1 imagem); acervo real de vídeo do FB é muito maior (centenas, crosspost dos Reels do IG) — contagem exata é a 1ª entrega da Etapa C.
- **Modelo proposto:** novas `hn_midia`, `hn_fila_processamento`, `hn_transcricoes`, `hn_segmentos`, `hn_falantes`; indicadores seguem em `social_posts` (+ colunas de Reel). Migrations em rascunho na Etapa B.
- **Pendências de decisão do Caio:** escopo dos vídeos; perfil de voz (local vs. Supabase); apresentadores Renan/Laís; recalcular alcance 0→null; apagar vídeo após processar; token Hugging Face (Etapa D).

### Etapa B — estrutura no banco (aplicada, 19/11/2026, com aprovação)
- Migrations aplicadas: `hn_06_base_conhecimento` (20261119115446), `hn_07_indicadores_reel` (20261119115456), `hn_08_indice_transcricoes_conta` (20261119115542). Arquivos em `supabase/migrations/`.
- Tabelas novas: `hn_midia`, `hn_fila_processamento` (status `pendente→baixado→transcrito→diarizado→identificado→concluido`, `erro`, `sem_fala`), `hn_transcricoes` (classe `fala`/`so_musica`/`sem_fala`), `hn_segmentos` (régua `inicio_s`/`fim_s`), `hn_falantes` (sem embedding — biometria fica no Mac). RLS por `minhas_contas()`/`meus_workspaces()`; escrita só service_role; anon nada.
- `social_posts` + colunas `reproducoes`, `tempo_medio_ms`, `tempo_total_ms`.
- Advisors: **nenhum alerta de segurança novo** (as 5 tabelas têm policy). 1 alerta de performance novo (FK `hn_transcricoes.conta_id` sem índice) **resolvido** pela hn_08. "Índices não usados" são só por serem novos (benigno).
- Teste de isolamento estendido (`supabase/tests/isolamento_rls.sql`) e rodado ao vivo: `"falhas": []` — A só vê o que é dele nas tabelas novas, não escreve, B não vê A, anon nada. Nada ficou gravado (o teste se desfaz).
- **Pendente:** Etapa C (coleta: `/video_reels`, `video_insights`, legendas, alcance 0→null com permissão).

### Etapa C — coleta de indicadores e legendas (em andamento, 19/11/2026)
- Código publicado da `social-coleta` (v10) == repo (commit 1775fd5). **Publicada v15** (com aprovação do Caio para publicar+rodar).
- **Descoberta-chave (depurando a coleta):** as métricas de Reel ficam em `/{video}/video_insights`, NÃO em `/{video}/insights` — por isso as 1 as versões gravavam vazio. Também: o `/posts` traz o vídeo com **id composto** e o `/video_reels` com **id puro do vídeo** → dois identificadores geravam duplicata.
- **Modelo final (v15):** `/video_reels` paginado é a **fonte única dos vídeos FB**, chaveada pelo `video_id`; o `/posts` trata só foto/álbum/texto. `fbVideoInsights` chama `/video_insights` direto (reproducoes/tempo_medio_ms/tempo_total_ms); `alcance` de Reel e de post descontinuado → `null`. Crossposts de `/videos` ficam de fora (sem dado no FB; vêm do Instagram).
- **Provado em produção:** `video_insights` grava reproduções (ex.: 16.920) e tempo; legenda vem do `description`/`message`; `alcance 0→null` aplicado. Bugs pré-existentes confirmados: `/posts` backfill retorna 0 (3.2) e cursor com token (3.3) — Fase 2.
- **Limpeza feita (com permissão):** apagados os vídeos FB duplicados (compostos + puros) e o `hn_midia`; o v15 reconstruiu limpo pelo `/video_reels`.
- **Resultado (19/11/2026, reconciliado):** **156 publicações FB** = **150 Reels** (chaveados por video_id) + 5 álbuns + 1 imagem. **0 duplicata** (0 id composto), `hn_midia` 1:1 (150 video_id distintos, 0 sem post), **0 alcance=0** (todos null). `/video_reels` paginado dá 150 (o cron foi além das 2 primeiras páginas). Duração: mediana 36s, `<90s`=119, `≥90s`=31 (os longos). Ex.: Reel com 1.128.808 reproduções.
- **Backfill do /posts FB marcado `completo`** (bug 3.2/3.3 travava e consumia o orçamento; não é necessário — vídeos vêm do `/video_reels`, fotos recentes pela diária). Corrigir o 3.2/3.3 de verdade fica para a Fase 2.
- **Gap fechado (v16):** `fbVideoInsights` traz também reações→`curtidas`, `post_video_social_actions`→`comentarios`/`compartilhamentos`. Reprocessando os 100 Reels (reset do `insights_em`); o cron completa (~5 min/rodada). Ex. real: Reel com 44.530 reproduções, 1.550 curtidas, 23 comentários, 2 compart.
- **Conjunto de indicadores do Reel agora completo:** reproduções, tempo médio/total, curtidas, comentários, compartilhamentos, legenda, alcance=null.
- Versões publicadas: v11→v16 (v16 é a boa). Cron roda v16. Repo em `supabase/functions/social-coleta/` == v16.
- **Critério de pronto da Etapa C:** ✔ toda publicação FB (106) no banco com legenda+indicadores, sem duplicata, contagem = inventário real (`/video_reels` 100 + 6). Falta só o cron terminar de reprocessar os 100 (automático).
- **Decisões do Caio (19/11/2026):** transcrever **só Reels de 10–90s** (= **111 vídeos**, ~1,14 h); perfil de voz **só no Mac**; apresentadores **Renan e Laís**; token HF por conta dele. (Memória: `hey-ninja-base-conhecimento-decisoes`.)
- **Etapa D (piloto) — bloqueada só pelo token HF do Caio.** Depois: montar pipeline local (venv no SSD, mlx-whisper large-v3 + pyannote community-1, espelhando o do Pedro Emanuel), baixar 10 Reels variados de 10–90s pelo `source`, transcrever+diarizar+identificar, mostrar ao Caio. Dado o tamanho da conversa, rodar a Etapa D numa sessão nova (contexto limpo).

## Pendências
- [ ] Aprovação da Fase 1
- [ ] Remover conta `demo` e workspace `demo` (aguardando permissão)
- [ ] Fase 2: tokens no Vault; trocar PK de posts/stories (ordem segura); corrigir alcance 0 do FB, backfill do FB travado e token no cursor
- [ ] Fase 4: remover `social_feed`, `social_validar_senha`, `social_definir_senha`, `painel_chave_hash` (com permissão)
- [ ] Apagar o schema `backup_20261009` depois que a Fase 2 estiver estável (com permissão)
