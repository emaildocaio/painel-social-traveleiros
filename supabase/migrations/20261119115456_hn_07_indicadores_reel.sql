-- Hey Ninja · Base de conhecimento · 07 — colunas de indicadores de Reel em social_posts.
--
-- Aplicada em 19/11/2026 (versão 20261119115456), com aprovação do Caio (Etapa B).
--
-- Reaproveita social_posts (os indicadores continuam aqui, como manda o plano). Só acrescenta
-- colunas; não altera nem apaga dado. O grant de SELECT em social_posts (migration hn_04) já
-- cobre colunas novas, então authenticated passa a lê-las sem mudança de policy.
--
-- Origem dos valores (GET /{video-id}/video_insights, confirmado na Etapa A, sem precisar de
-- pages_manage_engagement):
--   reproducoes     <- fb_reels_total_plays
--   tempo_medio_ms  <- post_video_avg_time_watched
--   tempo_total_ms  <- post_video_view_time
-- O gráfico de retenção (post_video_retention_graph) e a quebra de reações
-- (post_video_likes_by_reaction_type) ficam no insights jsonb, que já existe.
-- Curtidas/comentarios/compartilhamentos continuam nas colunas atuais.
-- Alcance de Reel não existe no nível de post → fica null (o 0→null dos 49 vídeos é à parte,
-- com permissão, na Etapa C).

alter table public.social_posts
  add column if not exists reproducoes    integer,  -- fb_reels_total_plays
  add column if not exists tempo_medio_ms integer,  -- post_video_avg_time_watched (ms)
  add column if not exists tempo_total_ms bigint;   -- post_video_view_time (ms)

comment on column public.social_posts.reproducoes    is 'Reels FB: fb_reels_total_plays (reproduções, com retomadas).';
comment on column public.social_posts.tempo_medio_ms is 'Reels FB: post_video_avg_time_watched, em ms.';
comment on column public.social_posts.tempo_total_ms is 'Reels FB: post_video_view_time, em ms.';
