# Hey Ninja — Progresso

> Leia este arquivo no início de cada sessão. Arquitetura e plano: `docs/arquitetura-hey-ninja.md`.

## Estado atual

| Item | Valor |
|---|---|
| Fase | **0 — Diagnóstico concluído, aguardando aprovação do Caio** |
| Migrations aplicadas pela Hey Ninja | nenhuma (existentes: `social_estrutura_base`, `social_feed_funcoes`, `social_disparar_coleta`) |
| `social-meta-oauth` publicada | v8 (o código local está **atrasado** — trazer o publicado antes de editar) |
| `social-coleta` publicada | v10 |
| Jobs pg_cron | `social-coleta-diaria` (03:00 UTC), `social-coleta-stories` (`20 */3`), `social-backfill` (`*/5`) — inalterados |
| Advisors (linha de base 09/10) | Segurança: 3 WARN (`pg_net` no public; `social_feed` SECURITY DEFINER executável por anon e authenticated), 11 INFO. Performance: 2 INFO |

## Fase 0 — 09/10/2026

- Feito: leitura do banco, cron, advisors, Edge Functions publicadas e painel. Documento `docs/arquitetura-hey-ninja.md`.
- Nada alterado.
- Problemas encontrados no sistema atual: alcance FB gravado como 0 (47/48 posts); backfill do FB travado desde 17:41 UTC; token de Página em texto no cursor de `social_sync_estado`; PK de posts/stories sem `conta_id`; coleta sequencial que não cabe 2 contas em 150 s.

## Pendências

- [ ] Aprovação da Fase 0
- [ ] Instalar `deno` localmente (para `deno check`)
- [ ] Remover conta `demo` (após aprovar a Fase 1 — pedir permissão)
