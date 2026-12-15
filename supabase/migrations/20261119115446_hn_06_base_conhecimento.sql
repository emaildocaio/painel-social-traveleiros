-- Hey Ninja · Base de conhecimento · 06 — mídia, fila, transcrição, segmentos, falantes.
--
-- Aplicada em 19/11/2026 (versão 20261119115446), com aprovação do Caio (Etapa B).
--
-- Só acrescenta tabelas novas (prefixo hn_). Não altera nem apaga nada do que existe.
-- Isolamento igual ao resto do Hey Ninja: authenticated só LÊ, e só o que pertence aos
-- seus workspaces (via hn_private.minhas_contas()/meus_workspaces()); escrita só pelo
-- service_role (o carregador do pipeline, que roda no Mac). anon: nenhum acesso.
-- Biometria: o embedding de voz NÃO fica no banco (dado biométrico; LGPD). Em hn_falantes
-- guardamos só o nome e um ponteiro para o perfil de voz guardado localmente no Mac.

-- ============================================================ tabelas

-- Um registro por vídeo da página (o que será baixado e processado).
create table public.hn_midia (
  id             uuid primary key default gen_random_uuid(),
  conta_id       uuid not null references public.social_contas (id) on delete cascade,
  rede           text not null default 'facebook' check (rede in ('instagram', 'facebook')),
  post_id        text,                 -- liga ao social_posts (conta_id, rede, post_id); sem FK rígida
  video_id       text not null,        -- id do vídeo na Meta (serve para source e video_insights)
  permalink      text,
  duracao_s      numeric,
  tamanho_bytes  bigint,
  caminho_local  text,                 -- onde o arquivo/áudio ficou no Mac (temporário)
  baixado_em     timestamptz,
  apagado_em     timestamptz,          -- quando o .mp4 foi apagado após processar (padrão)
  criado_em      timestamptz not null default now(),
  atualizado_em  timestamptz not null default now(),
  unique (conta_id, video_id)
);
comment on table public.hn_midia is 'Vídeos da página a processar (base de conhecimento). video_id = id do vídeo na Meta.';
create index hn_midia_conta_post_idx on public.hn_midia (conta_id, post_id);
create index hn_midia_conta_rede_idx on public.hn_midia (conta_id, rede);

-- Fila de processamento: um registro por vídeo, para parar e retomar sem refazer.
create table public.hn_fila_processamento (
  midia_id       uuid primary key references public.hn_midia (id) on delete cascade,
  conta_id       uuid not null references public.social_contas (id) on delete cascade,
  status         text not null default 'pendente'
                 check (status in ('pendente','baixado','transcrito','diarizado',
                                   'identificado','concluido','erro','sem_fala')),
  prioridade     smallint not null default 5,     -- 0 = urgente … 9 = backfill
  tentativas     smallint not null default 0,
  erro           text,
  agendado_para  timestamptz,
  iniciado_em    timestamptz,
  finalizado_em  timestamptz,
  atualizado_em  timestamptz not null default now()
);
comment on table public.hn_fila_processamento is 'Estado de cada vídeo: pendente→baixado→transcrito→diarizado→identificado→concluido; erro; sem_fala.';
create index hn_fila_status_idx on public.hn_fila_processamento (status, prioridade, agendado_para);
create index hn_fila_conta_idx  on public.hn_fila_processamento (conta_id);

-- Nome das vozes, por workspace. Sem embedding (biometria fica no Mac).
create table public.hn_falantes (
  id             uuid primary key default gen_random_uuid(),
  workspace_id   uuid not null references public.hn_workspaces (id) on delete cascade,
  nome           text not null,
  tipo           text not null default 'convidado'
                 check (tipo in ('apresentador','convidado','equipe','desconhecido')),
  ref_voz_local  text,                 -- ponteiro para o perfil de voz guardado no Mac (NÃO o embedding)
  observacao     text,
  criado_em      timestamptz not null default now(),
  unique (workspace_id, nome)
);
comment on table public.hn_falantes is 'Vozes com nome, por workspace. O embedding de voz (biometria) NÃO fica aqui; só um ponteiro local.';

-- Uma transcrição por vídeo.
create table public.hn_transcricoes (
  id              uuid primary key default gen_random_uuid(),
  midia_id        uuid not null unique references public.hn_midia (id) on delete cascade,
  conta_id        uuid not null references public.social_contas (id) on delete cascade,
  idioma          text default 'pt',
  modelo          text,                -- ex.: 'mlx-whisper large-v3'
  versao          text,                -- versões das libs (whisper/pyannote)
  classe          text not null default 'fala' check (classe in ('fala','so_musica','sem_fala')),
  texto_completo  text,
  confianca_media numeric,
  metadados       jsonb not null default '{}'::jsonb,  -- limiar, tempos de cada passo, modelos
  criado_em       timestamptz not null default now()
);
comment on table public.hn_transcricoes is 'Transcrição por vídeo. classe=so_musica/sem_fala evita gravar texto alucinado.';

-- Segmentos: a "régua" de tempo (para a Fase 1 alinhar as cenas aos mesmos segundos).
create table public.hn_segmentos (
  id             bigint generated always as identity primary key,
  transcricao_id uuid not null references public.hn_transcricoes (id) on delete cascade,
  conta_id       uuid not null references public.social_contas (id) on delete cascade,
  ordem          int not null,
  inicio_s       numeric not null,
  fim_s          numeric not null,
  texto          text,
  falante_id     uuid references public.hn_falantes (id) on delete set null,
  rotulo         text,                 -- SPEAKER_00 / nome / desconhecido_N
  confianca      numeric,
  unique (transcricao_id, ordem)
);
comment on table public.hn_segmentos is 'Trechos com inicio_s/fim_s (régua comum), texto e falante. falante_id nulo = desconhecido.';
create index hn_segmentos_transcricao_idx on public.hn_segmentos (transcricao_id, inicio_s);
create index hn_segmentos_falante_idx     on public.hn_segmentos (falante_id);
create index hn_segmentos_conta_idx       on public.hn_segmentos (conta_id);

-- ============================================================ RLS (leitura por membro; escrita só service_role)

alter table public.hn_midia              enable row level security;
alter table public.hn_fila_processamento enable row level security;
alter table public.hn_falantes           enable row level security;
alter table public.hn_transcricoes       enable row level security;
alter table public.hn_segmentos          enable row level security;

revoke all on public.hn_midia, public.hn_fila_processamento, public.hn_falantes,
              public.hn_transcricoes, public.hn_segmentos
  from public, anon, authenticated;

grant select on public.hn_midia, public.hn_fila_processamento, public.hn_falantes,
                public.hn_transcricoes, public.hn_segmentos
  to authenticated;

create policy hn_midia_leitura on public.hn_midia for select to authenticated
  using (conta_id in (select hn_private.minhas_contas()));
create policy hn_fila_leitura on public.hn_fila_processamento for select to authenticated
  using (conta_id in (select hn_private.minhas_contas()));
create policy hn_transcricoes_leitura on public.hn_transcricoes for select to authenticated
  using (conta_id in (select hn_private.minhas_contas()));
create policy hn_segmentos_leitura on public.hn_segmentos for select to authenticated
  using (conta_id in (select hn_private.minhas_contas()));
create policy hn_falantes_leitura on public.hn_falantes for select to authenticated
  using (workspace_id in (select hn_private.meus_workspaces()));
