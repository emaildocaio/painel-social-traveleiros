-- Hey Ninja · Fase 1 · 01 — backup das tabelas social_* antes da migração multi-criador.
-- Schema privado (não exposto pela API), sem acesso para anon/authenticated.
create schema if not exists backup_20261009;
revoke all on schema backup_20261009 from public, anon, authenticated;

create table backup_20261009.social_contas           as table public.social_contas;
create table backup_20261009.social_conexoes         as table public.social_conexoes;
create table backup_20261009.social_oauth_states     as table public.social_oauth_states;
create table backup_20261009.social_perfis_hist      as table public.social_perfis_hist;
create table backup_20261009.social_posts            as table public.social_posts;
create table backup_20261009.social_stories          as table public.social_stories;
create table backup_20261009.social_metricas_diarias as table public.social_metricas_diarias;
create table backup_20261009.social_sync_estado      as table public.social_sync_estado;
create table backup_20261009.social_coletas_log      as table public.social_coletas_log;
create table backup_20261009.social_config           as table public.social_config;
create table backup_20261009.social_planos           as table public.social_planos;

revoke all on all tables in schema backup_20261009 from public, anon, authenticated;
