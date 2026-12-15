-- Hey Ninja · Base de conhecimento · 08 — índice de cobertura da FK conta_id em hn_transcricoes.
-- Resolve o advisor de performance "unindexed_foreign_keys" (0001) aberto pela hn_06.
create index if not exists hn_transcricoes_conta_idx on public.hn_transcricoes (conta_id);
