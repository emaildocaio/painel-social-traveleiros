# Hey Ninja — Arquitetura e plano de migração (Fase 0)

> Diagnóstico feito em 09/10/2026, só leitura. Nada foi alterado no banco, nas Edge Functions, no cron nem no app da Meta.
> Fonte: o banco ao vivo (`zgpolatyyqxhdwborkbh`), o código **publicado** das Edge Functions (baixado do Supabase) e o repositório `painel-social-traveleiros`.

---

## 1. Resumo para leigo

- Hoje o sistema é um painel para **uma marca** (Traveleiros), protegido por uma **senha compartilhada**. Funciona, mas não separa criadores: quem tem a senha de uma conta só não vê as outras porque a senha é diferente.
- A Hey Ninja vai trocar a senha por **login individual** (link no e-mail ou Google) e por **"espaços de trabalho" (workspaces)**: cada criador tem o seu, e o próprio banco de dados impede que um veja o do outro.
- O botão "Conectar minhas redes" vai criar a conta do criador sozinho, a partir do que ele autorizar na Meta, por um de dois caminhos (com ou sem Página do Facebook).
- A coleta passa a rodar **uma conta por vez numa fila**, para um criador grande não atrasar os outros.
- Encontrei **5 problemas no sistema atual** que precisam ser corrigidos no caminho (seção 3). Nenhum derruba a Traveleiros hoje, mas dois deles quebrariam o produto com mais de um criador.

---

## 2. O que existe hoje (estado real)

### 2.1 Banco (schema `public`)

| Tabela | Linhas (09/10, 18h UTC) | Observação |
|---|---|---|
| `social_contas` | 2 (`traveleiros` ativa, `demo` inativa) | `painel_chave_hash` = senha do painel |
| `social_conexoes` | 2 | **`user_token` e `page_token` em texto puro** |
| `social_oauth_states` | 11 | sem índice em `conta_id` (advisor INFO) |
| `social_posts` | 1.591 (Traveleiros: 1.263 IG + 48 FB) | **chave primária `(rede, post_id)` — sem `conta_id`** |
| `social_stories` | 11 | **chave primária `story_id` — sem `conta_id`** |
| `social_metricas_diarias` | 419 | PK `(conta_id, rede, metrica, data)` ✔ |
| `social_perfis_hist` | 86 | |
| `social_sync_estado` | 2 | **o cursor do FB guarda uma URL com `access_token` em texto puro** |
| `social_coletas_log` | 12 | |
| `social_config` | 4 | `cron_secret`, `functions_url`, `graph_version`, `painel_url` |
| `social_planos` | 6 | |

- RLS ligado em todas, **nenhuma policy**, nenhum grant para `anon`/`authenticated` (confirmado em `information_schema.role_table_grants`).
- `auth.users`: **0 usuários**. O Supabase Auth ainda não é usado.
- Vault (`supabase_vault`) instalado, **0 segredos**. `pgmq` disponível, não instalado. `pg_net` instalado **no schema public**.
- Migrations registradas: `social_estrutura_base`, `social_feed_funcoes`, `social_disparar_coleta`.

**Funções SQL**

| Função | Tipo | Quem executa |
|---|---|---|
| `social_feed(p_conta, p_key)` | SECURITY DEFINER | anon, authenticated, service_role |
| `social_bloco_rede(p_conta uuid, p_rede)` | SECURITY DEFINER | service_role |
| `social_validar_senha`, `social_definir_senha` | SECURITY DEFINER | service_role |
| `social_disparar_coleta(p_rotina, p_conta)` | SECURITY DEFINER | service_role (usa `pg_net` → `social-coleta`) |

**pg_cron** (todos ativos, todas as execuções com sucesso)

| Job | Agenda | Comando |
|---|---|---|
| `social-coleta-diaria` | `0 3 * * *` | `social_disparar_coleta('diaria')` |
| `social-coleta-stories` | `20 */3 * * *` | `social_disparar_coleta('stories')` |
| `social-backfill` | `*/5 * * * *` | `social_disparar_coleta('backfill')` |

**Advisors hoje** — segurança: 3 WARN já existentes (`pg_net` no public; `social_feed` executável por anon e por authenticated como SECURITY DEFINER) + 11 INFO (RLS sem policy). Performance: 2 INFO. Esses são a **linha de base**; o critério de pronto é "nenhum WARN **novo**" — e o plano elimina os dois WARN do `social_feed`.

### 2.2 Edge Functions (versão publicada)

| Função | Versão | `verify_jwt` | O que faz |
|---|---|---|---|
| `social-meta-oauth` | 8 | false | GET `?conta=` → diálogo Meta (`config_id`, `auth_type=rerequest`); callback troca code → token longo, acha Página (inclusive por ID quando não vem em `/me/accounts`, com diagnóstico via `debug_token`), grava tokens, dispara 1ª coleta. POST `{conta, senha, user_token}` = conexão por token colado. |
| `social-coleta` | 10 | false | Protegida por `x-cron-secret`. Percorre **todas** as contas conectadas em sequência, numa única chamada, com orçamento de 110 s. |

> ⚠️ **O código do repositório está atrasado em relação ao publicado.** O `social-meta-oauth/index.ts` local não tem o fluxo POST, o `rerequest`, a busca da Página por ID nem o `debug_token`. Antes de qualquer mudança (Fase 2), o código publicado precisa ser trazido para o repositório e comitado como ponto de partida.

### 2.3 Painel

Next.js 16, export estático no GitHub Pages (`basePath /painel-social-traveleiros`). Um `page.tsx` de 914 linhas chama `POST /rest/v1/rpc/social_feed` com a chave publicável + senha. `?conta=` fica em `sessionStorage`; `?k=` é o "link mágico" com a senha. Tema "Traveleiros" (Geist, mar/areia) direto no `globals.css`.

### 2.4 Coletas (log)

- A Traveleiros conectou em 09/10 às 17:26 UTC. Instagram: histórico completo (1.263 posts, desde 2017), **1.123 ainda sem insights**, sendo completados a ~25 por rodada (≈ 4 h para terminar).
- Facebook: só **48 posts** (fev–set/2026) e o backfill está **parado desde 17:41** (ver 3.2).
- Cada rodada usa ~110 s dos ~150 s que a Edge Function permite.

---

## 3. Problemas encontrados no sistema atual

| # | Problema | Evidência | Gravidade |
|---|---|---|---|
| 3.1 | **Alcance zerado do FB gravado como 0.** A lição aprendida não foi aplicada: o código faz `post_total_media_view_unique ?? post_impressions_unique`, e `??` só pula `null`, não `0`. | 47 de 48 posts FB com `alcance = 0`, todos com `post_media_view > 0`. | Média — dado errado no painel |
| 3.2 | **Backfill do FB travado.** A função `graph()` trata o erro code 1 ("reduce the amount of data") como transitório e tenta 3 vezes com espera **antes** de o backfill reduzir o lote. Somado ao cursor salvo com `limit=12`, cada rodada gasta o orçamento e termina com `paginas: 0`. | Logs 8–11: `facebook_posts {total 0, limite 6, paginas 0}`. | Média |
| 3.3 | **Token da Página em texto puro no cursor** (`social_sync_estado.cursor` guarda a URL `paging.next` com `access_token=`). | Linha do FB em `social_sync_estado`. | Alta (vazamento de credencial) |
| 3.4 | **Posts e stories sem `conta_id` na chave.** Se dois workspaces conectarem a mesma Página/IG, o `upsert` de um "rouba" as linhas do outro (troca o `conta_id`). | PK `(rede, post_id)` e `(story_id)`. | Alta para multi-criador |
| 3.5 | **Coleta sequencial numa chamada só.** Uma conta já consome ~110 s; a segunda conta numa mesma chamada estoura o limite da Edge Function. | `duracao_ms` ≈ 110–151 s por rodada. | Alta para multi-criador |

Também: tokens em texto puro em `social_conexoes`; `GRAPH_VERSION=v23.0` enquanto a Meta já devolve cursores `v26.0` (funciona, mas a v23 tem data de expiração — ver riscos).

---

## 4. Modelo de dados proposto

### 4.1 Diagrama

```mermaid
erDiagram
    auth_users ||--o{ hn_membros : "participa"
    hn_workspaces ||--o{ hn_membros : "tem"
    hn_workspaces ||--|| hn_planos_assinatura : "assina"
    hn_workspaces ||--o{ social_contas : "possui"
    hn_workspaces ||--o{ hn_convites : "convida"
    auth_users ||--o| hn_admins_plataforma : "pode ser"
    social_contas ||--o| social_conexoes : "conectada por"
    social_conexoes ||--o{ vault_secrets : "tokens (cifrados)"
    social_contas ||--o{ social_posts : ""
    social_contas ||--o{ social_stories : ""
    social_contas ||--o{ social_metricas_diarias : ""
    social_contas ||--o{ social_perfis_hist : ""
    social_contas ||--o{ social_planos : ""
    social_contas ||--o{ social_jobs : "fila de coleta"
    social_contas ||--o{ social_coletas_log : ""
```

Em texto:

```
usuário (auth.users) ──< hn_membros >── hn_workspaces ──< social_contas ──< posts / stories / métricas / perfis / planos
   papel: dono | editor | leitor          │                    │
                                          └─ hn_planos_assinatura   └─ social_conexoes ──> Vault (tokens cifrados)
```

### 4.2 Tabelas novas (Fase 1)

| Tabela | Colunas principais | Para quê |
|---|---|---|
| `hn_workspaces` | `id`, `nome`, `slug` (único), `criado_por`, `criado_em`, `status` (`ativo`/`suspenso`) | O "espaço" de cada criador |
| `hn_membros` | `workspace_id`, `user_id`, `papel` (`dono`/`editor`/`leitor`), `criado_em`; PK `(workspace_id, user_id)` | Quem vê o quê |
| `hn_planos_assinatura` | `workspace_id` (PK), `plano` (`gratis`/`pro`…), `status` (`trial`/`ativo`/`inadimplente`/`cancelado`), `trial_ate`, `atualizado_em` | Placeholder de cobrança (sem gateway) |
| `hn_convites` | `email`, `workspace_id`, `papel`, `admin_plataforma` (bool), `aceito_em` | Vincula alguém **que ainda não tem login**. Um gatilho em `auth.users` transforma o convite em membro no 1º login. Assim a Traveleiros vira de `emaildocaio@gmail.com` **sem enviar e-mail nenhum** agora. |
| `hn_admins_plataforma` | `user_id` (PK) | Papel `admin_plataforma` (área de administração da Fase 4) |

### 4.3 Mudanças nas tabelas existentes

| Tabela | Mudança | Destrutiva? |
|---|---|---|
| `social_contas` | `+ workspace_id uuid not null references hn_workspaces`; `painel_chave_hash` fica até a Fase 4 e depois sai | Não (a remoção da coluna sim, na Fase 4) |
| `social_conexoes` | `+ ig_token_expira_em`, `+ user_token_secret_id`, `+ page_token_secret_id` (ids no Vault); `provedor` aceita `facebook_login_business` e `instagram_login`; tokens em texto puro zerados **depois** que as funções lerem do Vault | Zerar tokens: sim (com backup e permissão) |
| `social_posts` | PK passa a `(conta_id, rede, post_id)` | Troca de chave — dados preservados; backup antes |
| `social_stories` | PK passa a `(conta_id, story_id)` | Idem |
| `social_sync_estado` | cursor salvo **sem** `access_token` (a função remove antes de gravar e recoloca ao usar); limpar o cursor atual | Limpa 1 cursor (FB) — o backfill do FB recomeça do início, sem perder posts (é upsert) |
| `social_oauth_states` | `+ user_id`, `+ workspace_id`, `+ fluxo` (`facebook`/`instagram`), `conta_id` vira opcional; índice em `conta_id` | Não |
| novo: `social_jobs` | fila (seção 6) | — |

### 4.4 Isolamento (RLS)

- Função auxiliar `hn_meus_workspaces()` (`SECURITY DEFINER`, `stable`, `search_path` fixo, sem grant para `anon`) que devolve os `workspace_id` do `auth.uid()`.
- Policies **só de leitura** (`SELECT`) para `authenticated`:
  - `hn_workspaces`, `hn_membros`, `hn_planos_assinatura`: membro do workspace.
  - `social_contas`: `workspace_id in (select hn_meus_workspaces())`.
  - `social_posts`, `social_stories`, `social_metricas_diarias`, `social_perfis_hist`, `social_planos`, `social_coletas_log`: `conta_id in (contas dos meus workspaces)`.
  - Admin da plataforma: policy adicional que libera leitura de tudo.
- **Sem policy e sem grant** (só service role): `social_conexoes` (tokens), `social_oauth_states`, `social_config`, `social_sync_estado`, `social_jobs`. O status da conexão chega ao painel por uma função que devolve só campos não sensíveis.
- `anon`: nenhum grant em nada.
- Escrita pelo usuário: nenhuma direta. Ações (conectar, desconectar, convidar) passam por Edge Function ou RPC com checagem de papel.
- Padrão de performance do Supabase: `(select auth.uid())` nas policies + índices em `conta_id`/`workspace_id`.

### 4.5 Substituto do `social_feed`

`hn_feed(p_conta text default null)` — **SECURITY INVOKER** (roda com as permissões do usuário, então o RLS se aplica sozinho e o advisor não acusa nada). Devolve exatamente o mesmo JSON de hoje (`conta`, `conexao`, `instagram`, `facebook`, `plano`), para o painel mudar o mínimo. Sem `p_conta`, usa a primeira conta do workspace do usuário. O `social_feed(senha)` continua funcionando em paralelo até a Fase 4; só então é removido (com permissão).

---

## 5. Plano de migração da Traveleiros

Princípio: **primeiro somar, depois trocar, por último remover.** O painel atual continua abrindo em todos os passos.

| Passo | O que acontece | Fase | Risco para produção |
|---|---|---|---|
| 0 | Trazer o código publicado das Edge Functions para o repositório (branch `hey-ninja`) | 1 | Nenhum |
| 1 | Backup: `create table backup_20261009.social_* as select …` de todas as tabelas `social_*` | 1 | Nenhum |
| 2 | Criar `hn_*`, `hn_convites`, gatilho em `auth.users` | 1 | Nenhum |
| 3 | Criar workspace "Traveleiros", plano placeholder, convite `emaildocaio@gmail.com` como `dono` + `admin_plataforma` | 1 | Nenhum |
| 4 | `social_contas.workspace_id`: adicionar nulo → preencher → `not null` | 1 | Nenhum |
| 5 | Índices únicos novos `(conta_id, rede, post_id)` e `(conta_id, story_id)` ao lado das PKs atuais | 1 | Nenhum |
| 6 | Policies RLS + `hn_feed` + teste de isolamento | 1 | Nenhum (o painel atual não usa RLS) |
| 7 | Copiar tokens para o Vault; funções passam a ler do Vault | 2 | Baixo — fazer com o painel aberto e coletar manualmente para provar |
| 8 | Publicar `social-coleta` com `onConflict` novo; depois trocar as PKs | 2/3 | Baixo — ordem importa (seção 8) |
| 9 | Zerar tokens em texto puro e o cursor com token | 2 | Precisa permissão |
| 10 | Fila de coleta; cron passa a enfileirar | 3 | Precisa permissão (altera jobs) |
| 11 | Painel novo com login; Caio entra e o convite vira membro | 4 | Precisa permissão (push na `main`) |
| 12 | Remover `social_feed(senha)`, `social_validar_senha`, `social_definir_senha`, coluna `painel_chave_hash`, POST de token colado | 4 | Precisa permissão |
| — | Remover conta `demo` (280 posts, 8 stories, 120 métricas fictícios) | após aprovar a Fase 1 | Precisa permissão |

---

## 6. Mudanças em cada função

### 6.1 SQL

| Função | Mudança |
|---|---|
| `social_feed` | Mantida até a Fase 4, depois removida. Substituída por `hn_feed` (invoker). |
| `social_bloco_rede` | Vira `SECURITY INVOKER` (ou nova `hn_bloco_rede`) para respeitar o RLS. |
| `social_validar_senha` / `social_definir_senha` | Removidas na Fase 4. |
| `social_disparar_coleta` | Substituída por `social_enfileirar(rotina)` (cria jobs) e `social_despachar()` (pega jobs prontos e chama a Edge Function, um por conta). |
| novas | `hn_meus_workspaces()`, `hn_ao_criar_usuario()` (gatilho de convite), `hn_criar_workspace(nome)` (1º login de criador novo), `social_token(conta_id)` (lê do Vault — **só service role**), `hn_saude_contas()` (visão de saúde). |

### 6.2 `social-meta-oauth` (Fase 2)

1. **Início autenticado.** O redirecionamento do navegador não carrega o JWT, então o início vira um `POST /iniciar` com `Authorization: Bearer <jwt>`: a função valida o usuário (`auth.getUser`), confere o papel (`dono`/`editor`) no workspace, grava o `state` com `user_id`, `workspace_id` e `fluxo`, e devolve a URL da Meta. O painel faz o redirecionamento. O callback continua GET público, validado pelo `state` (uso único, 30 min).
2. **Dois fluxos:**
   - `facebook` → Facebook Login for Business com `config_id` + `auth_type=rerequest`, como hoje.
   - `instagram` → Instagram API with Instagram Login (`instagram.com/oauth/authorize`, escopos `instagram_business_basic` e `instagram_business_manage_insights`). Token curto → token longo de 60 dias (`graph.instagram.com/access_token`), **que precisa ser renovado** (`refresh_access_token`) — a coleta faz isso quando faltar menos de 15 dias.
3. **Conta criada automaticamente** a partir do perfil autorizado (nome, @, Página). Se a autorização trouxer mais de uma Página com IG, o painel mostra uma escolha. Se o mesmo IG/Página já estiver conectado em **outro** workspace, recusa com a mensagem "este perfil já está conectado em outra conta Hey Ninja — peça um convite ao dono".
4. **Lições aprendidas aplicadas:** `rerequest` (já está), Página por ID + `debug_token → granular_scopes` (já está; generalizar: sem `fb_page_id` esperado, usar os `target_ids` de `pages_show_list` do `granular_scopes` para achar a Página), validação do `client_id` no redirecionamento como teste de secrets.
5. **Retorno em linguagem simples:** `?conexao=ok|parcial|erro&codigo=<código>`; o painel traduz o código em "o que conectou / o que faltou / como resolver" (ex.: `ig_sem_pagina` → "seu Instagram não está vinculado a uma Página — conecte pelo caminho Só Instagram").
6. **Tokens direto para o Vault.**
7. **Fluxo POST de token colado:** removido na Fase 4 (depende da senha do painel, que deixa de existir).
8. **Nova função `social-meta-webhooks`** (ou rota na mesma função): *Deauthorize callback* (marca a conexão como `revogado`, apaga os tokens) e *Data deletion callback* (valida o `signed_request` com HMAC-SHA256 do app secret, apaga dados e tokens do usuário, devolve `{url, confirmation_code}` e uma página de status). O Instagram Login tem os seus próprios callbacks de desautorização e exclusão, configurados no produto Instagram — a mesma função atende os dois.

### 6.3 `social-coleta` (Fases 2 e 3)

1. **Uma conta por chamada** (`{job_id}`), lendo o token do Vault.
2. **Por provedor:** com `instagram_login`, usa `graph.instagram.com` e o token do IG (sem Facebook); com `facebook_login_business`, como hoje.
3. **Correções:** alcance FB `0` → `null` quando `post_media_view > 0` (e recalcular os 47 posts existentes); erro code 1 **sai** da lista de "transitórios" do `graph()` para o lote cair pela metade na hora; cursor gravado sem `access_token`; `onConflict` com `conta_id`.
4. **Rate limit:** ler `x-business-use-case-usage` (e `x-app-usage`) em toda resposta, guardar o maior percentual por conta; acima de 75 % reagendar o job (`agendado_para = now() + estimated_time_to_regain_access`) em vez de insistir.
5. **Renovação do token do Instagram Login** e marcação `revogado` em erro 190 com subcódigo de revogação (458/460).

### 6.4 Fila (Fase 3)

**Escolha: tabela `social_jobs`** em vez de `pgmq`, porque precisamos de prioridade, agendamento futuro e histórico para a visão de saúde — o `pgmq` não tem prioridade.

```
social_jobs(id, conta_id, rotina, prioridade, status[pendente|rodando|ok|erro|adiado],
            agendado_para, tentativas, iniciado_em, finalizado_em, erro)
```

- Os 3 crons atuais passam a **enfileirar** (um job por conta) em vez de chamar a função; um cron novo `social-despachar` (a cada minuto) pega até N jobs prontos com `for update skip locked` e chama a Edge Function, um por job, via `pg_net`.
- Prioridade 0 para conta recém-conectada (1ª coleta em minutos), 5 para diária, 9 para backfill.
- Espaçamento: no máximo 1 job rodando por conta e N simultâneos no total; reagendamento pelo header de uso.
- Visão `hn_saude_contas`: última coleta ok, erros nas últimas 24 h, status da conexão, dias até o token expirar, insights pendentes, % de uso de rate limit.

---

## 7. Riscos

| Risco | Impacto | Mitigação |
|---|---|---|
| **App em modo desenvolvimento** | Só quem tem função no app conecta ("Aplicativo inativo" para os outros) | Fases 2–4 testadas com testadores convidados; Fase 5 libera |
| **App Review da Meta** recusar permissões | Criadores de fora não conectam | Pedir só o que o código usa. Ex.: `business_management` hoje **não é chamado** diretamente — verificar na Fase 5 se a busca da Página de portfólio depende dele antes de pedir |
| **Instagram Login exige produto e secrets próprios** (app ID e secret do Instagram são diferentes dos do Facebook) | Fluxo "Só Instagram" não funciona sem configuração | Checklist para o Caio na Fase 2 (secrets `INSTAGRAM_APP_ID`/`INSTAGRAM_APP_SECRET`) |
| **Token do Instagram Login expira em 60 dias** | Coleta para sem aviso | Renovação automática + alerta na saúde |
| **Troca de PK em `social_posts`** com a função antiga ainda publicada | `upsert` falha ("no unique constraint matching ON CONFLICT") e a coleta para | Ordem: criar índice único novo → publicar função nova → trocar PK. Manter o índice antigo até confirmar |
| **Mesmo perfil em dois workspaces** | Dados duplicados ou "roubados" | Bloqueio na conexão + PK com `conta_id`; acesso compartilhado (ex.: agência) é por **convite** de membro |
| **Limites da Edge Function** (~150 s, invocações/mês, conexões do `pg_net`) | Coleta incompleta com muitos criadores | Fila por conta; checar o plano do Supabase antes de abrir para muitos criadores |
| **Rate limit da Meta (BUC)** por Página/IG | Erros 4/17/32/613, bloqueio temporário | Leitura do header + reagendamento |
| **Versão da Graph v23** | A Meta desliga versões ~2 anos após o lançamento | `graph_version` já é configurável; subir para a versão vigente na Fase 3 e testar métricas |
| **Código local ≠ publicado** | Republicar o código local desfaria correções de produção | Passo 0 do plano |
| **Login com Google** exige cliente OAuth no Google Cloud | Só o link mágico funciona até lá | Checklist do Caio na Fase 4 |
| **E-mails do link mágico** pelo SMTP padrão do Supabase têm limite baixo (poucos por hora) | Criadores não recebem o link | Configurar SMTP próprio (ex.: Resend) antes de abrir — depende do Caio |
| **Site estático e URL `…/painel-social-traveleiros`** | Marca errada no endereço; redirecionamento do login precisa da URL exata | Continua estático (o Supabase Auth funciona só no navegador). Domínio próprio fica em "Sugestões" |
| **LGPD** | Dados de terceiros (seguidores, posts) e exclusão a pedido | Callback de exclusão, política de privacidade (Fase 5), tokens cifrados, mínimo acesso |
| **Ferramentas de teste** | `deno` não está instalado nesta máquina | Instalar (`brew install deno`) na Fase 1 para rodar `deno check` |

---

## 8. Ordem segura para a troca de chave dos posts

1. `create unique index … on social_posts (conta_id, rede, post_id)` (sem remover a PK atual).
2. Publicar `social-coleta` com `onConflict: "conta_id,rede,post_id"`.
3. Rodar uma coleta e conferir o log.
4. `alter table … drop constraint social_posts_pkey, add primary key using index …`.
5. O mesmo para `social_stories`.

---

## 9. O que o Caio vai precisar fazer (visão geral)

| Quando | O quê |
|---|---|
| Fase 1 | Aprovar as migrations e a remoção da conta `demo` |
| Fase 2 | Adicionar o produto **Instagram** (API with Instagram Login) no app da Meta e cadastrar a URI de redirecionamento; cadastrar `INSTAGRAM_APP_ID`/`INSTAGRAM_APP_SECRET` (copiando o valor **revelado**); cadastrar as URLs de desautorização e exclusão; convidar 1–2 testadores |
| Fase 4 | Criar o cliente OAuth do Google (opcional); configurar SMTP; aprovar o push na `main` |
| Fase 5 | Verificação da empresa, políticas, App Review, modo "Ao vivo" |

---

## 10. Sugestões para depois

- Domínio próprio (ex.: `app.heyninja.com.br`) e repositório com nome da marca.
- Alertas por e-mail quando a conexão cair ou o token estiver para expirar.
- Mover `pg_net` para fora do schema `public` (WARN já existente).
- Reduzir o histórico enviado pelo `hn_feed` (hoje manda todos os posts de todos os anos de uma vez — com criadores maiores, paginar).
- Geração automática do "Plano da semana" por IA.
