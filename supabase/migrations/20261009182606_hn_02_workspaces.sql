-- Hey Ninja · Fase 1 · 02 — workspaces, membros, plano (placeholder), convites e admins da plataforma.
--
-- Atenção: no schema public os defaults do Supabase dão acesso total a anon/authenticated
-- em tabela e função novas. Por isso todo objeto aqui revoga explicitamente esse acesso;
-- as permissões de leitura são concedidas na migration 04, junto com as policies.

-- Funções internas ficam num schema que a API não expõe.
create schema if not exists hn_private;
revoke all on schema hn_private from public, anon;
grant usage on schema hn_private to authenticated, service_role;

-- ---------------------------------------------------------------- tabelas
create table public.hn_workspaces (
  id         uuid primary key default gen_random_uuid(),
  nome       text not null check (length(trim(nome)) between 1 and 120),
  slug       text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{1,58}[a-z0-9]$'),
  status     text not null default 'ativo' check (status in ('ativo', 'suspenso')),
  criado_por uuid references auth.users (id) on delete set null,
  criado_em  timestamptz not null default now()
);
create index hn_workspaces_criado_por_idx on public.hn_workspaces (criado_por);
comment on table public.hn_workspaces is 'Espaço de um criador. Contas sociais pertencem a um workspace; o acesso é por hn_membros.';

create table public.hn_membros (
  workspace_id uuid not null references public.hn_workspaces (id) on delete cascade,
  user_id      uuid not null references auth.users (id) on delete cascade,
  papel        text not null check (papel in ('dono', 'editor', 'leitor')),
  criado_em    timestamptz not null default now(),
  primary key (workspace_id, user_id)
);
create index hn_membros_user_idx on public.hn_membros (user_id);

create table public.hn_planos_assinatura (
  workspace_id  uuid primary key references public.hn_workspaces (id) on delete cascade,
  plano         text not null default 'gratis' check (plano in ('gratis', 'pro', 'agencia', 'interno')),
  status        text not null default 'trial' check (status in ('trial', 'ativo', 'inadimplente', 'cancelado')),
  trial_ate     timestamptz,
  atualizado_em timestamptz not null default now()
);
comment on table public.hn_planos_assinatura is 'Placeholder de plano/status. Sem cobrança até a Fase 6.';

create table public.hn_convites (
  id               uuid primary key default gen_random_uuid(),
  email            text not null check (email = lower(trim(email))),
  workspace_id     uuid references public.hn_workspaces (id) on delete cascade,
  papel            text check (papel in ('dono', 'editor', 'leitor')),
  admin_plataforma boolean not null default false,
  criado_em        timestamptz not null default now(),
  aceito_em        timestamptz,
  aceito_por       uuid references auth.users (id) on delete set null,
  check ((workspace_id is null) = (papel is null)),
  check (workspace_id is not null or admin_plataforma)
);
create index hn_convites_email_pendente_idx on public.hn_convites (email) where aceito_em is null;
create index hn_convites_workspace_idx on public.hn_convites (workspace_id);
create index hn_convites_aceito_por_idx on public.hn_convites (aceito_por);
comment on table public.hn_convites is 'Acesso para quem ainda não tem login: vira membro/admin no primeiro login (gatilho em auth.users). Não envia e-mail.';

create table public.hn_admins_plataforma (
  user_id   uuid primary key references auth.users (id) on delete cascade,
  criado_em timestamptz not null default now()
);

alter table public.hn_workspaces        enable row level security;
alter table public.hn_membros           enable row level security;
alter table public.hn_planos_assinatura enable row level security;
alter table public.hn_convites          enable row level security;
alter table public.hn_admins_plataforma enable row level security;

revoke all on public.hn_workspaces, public.hn_membros, public.hn_planos_assinatura,
              public.hn_convites, public.hn_admins_plataforma
  from public, anon, authenticated;

-- ---------------------------------------------------------------- auxiliares de acesso
create function hn_private.eh_admin()
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.hn_admins_plataforma a where a.user_id = (select auth.uid()));
$$;

-- Workspaces que o usuário logado pode ler (admin da plataforma: todos).
create function hn_private.meus_workspaces()
returns setof uuid
language sql stable security definer
set search_path = ''
as $$
  select m.workspace_id from public.hn_membros m where m.user_id = (select auth.uid())
  union
  select w.id from public.hn_workspaces w where (select hn_private.eh_admin());
$$;

revoke all on function hn_private.eh_admin(), hn_private.meus_workspaces() from public, anon;
grant execute on function hn_private.eh_admin(), hn_private.meus_workspaces() to authenticated, service_role;

-- ---------------------------------------------------------------- primeiro login
-- Convites pendentes do e-mail viram membro/admin. Sem convite de workspace,
-- o usuário ganha um workspace próprio (criador novo se cadastrando).
create function hn_private.ao_criar_usuario()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_email text := lower(trim(new.email));
  v_tem_workspace boolean := false;
  v_ws uuid;
  v_nome text;
  cv record;
begin
  if v_email is not null then
    for cv in
      select * from public.hn_convites where email = v_email and aceito_em is null for update
    loop
      if cv.workspace_id is not null then
        insert into public.hn_membros (workspace_id, user_id, papel)
        values (cv.workspace_id, new.id, cv.papel)
        on conflict (workspace_id, user_id) do update set papel = excluded.papel;
        v_tem_workspace := true;
      end if;
      if cv.admin_plataforma then
        insert into public.hn_admins_plataforma (user_id) values (new.id) on conflict do nothing;
      end if;
      update public.hn_convites set aceito_em = now(), aceito_por = new.id where id = cv.id;
    end loop;
  end if;

  if not v_tem_workspace then
    v_nome := coalesce(
      nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''),
      nullif(trim(new.raw_user_meta_data ->> 'name'), ''),
      nullif(split_part(coalesce(v_email, ''), '@', 1), ''),
      'Meu workspace');
    insert into public.hn_workspaces (nome, slug, criado_por)
    values (left(v_nome, 120), 'ws-' || left(replace(new.id::text, '-', ''), 12), new.id)
    returning id into v_ws;
    insert into public.hn_membros (workspace_id, user_id, papel) values (v_ws, new.id, 'dono');
    insert into public.hn_planos_assinatura (workspace_id) values (v_ws);
  end if;
  return new;
end;
$$;
revoke all on function hn_private.ao_criar_usuario() from public, anon, authenticated;

create trigger hn_ao_criar_usuario
  after insert on auth.users
  for each row execute function hn_private.ao_criar_usuario();
