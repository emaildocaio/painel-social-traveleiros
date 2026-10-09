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

## Pendências
- [ ] Aprovação da Fase 1
- [ ] Remover conta `demo` e workspace `demo` (aguardando permissão)
- [ ] Fase 2: tokens no Vault; trocar PK de posts/stories (ordem segura); corrigir alcance 0 do FB, backfill do FB travado e token no cursor
- [ ] Fase 4: remover `social_feed`, `social_validar_senha`, `social_definir_senha`, `painel_chave_hash` (com permissão)
- [ ] Apagar o schema `backup_20261009` depois que a Fase 2 estiver estável (com permissão)
