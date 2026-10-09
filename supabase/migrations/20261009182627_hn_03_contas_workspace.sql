-- Hey Ninja · Fase 1 · 03 — contas ligadas a workspaces; Traveleiros vira o 1º workspace.
-- Só acrescenta: nenhuma linha de dado é apagada nem alterada além do novo workspace_id.

alter table public.social_contas
  add column workspace_id uuid references public.hn_workspaces (id) on delete restrict;

do $$
declare
  v_trav uuid;
  v_demo uuid;
begin
  insert into public.hn_workspaces (nome, slug) values ('Traveleiros', 'traveleiros') returning id into v_trav;
  insert into public.hn_planos_assinatura (workspace_id, plano, status) values (v_trav, 'interno', 'ativo');
  update public.social_contas set workspace_id = v_trav where slug = 'traveleiros';

  -- A conta demo (fictícia, inativa) fica isolada no próprio workspace, sem membros,
  -- até ser removida com autorização.
  insert into public.hn_workspaces (nome, slug) values ('Demo (dados fictícios)', 'demo') returning id into v_demo;
  insert into public.hn_planos_assinatura (workspace_id, plano, status) values (v_demo, 'interno', 'cancelado');
  update public.social_contas set workspace_id = v_demo where slug = 'demo';

  -- Dono da Traveleiros + admin da plataforma no primeiro login (sem enviar e-mail agora).
  insert into public.hn_convites (email, workspace_id, papel, admin_plataforma)
  values ('emaildocaio@gmail.com', v_trav, 'dono', true);

  if exists (select 1 from public.social_contas where workspace_id is null) then
    raise exception 'há contas sem workspace — migração abortada';
  end if;
end;
$$;

alter table public.social_contas alter column workspace_id set not null;
create index social_contas_workspace_idx on public.social_contas (workspace_id);

-- Chaves por conta (preparação da troca de PK na Fase 2; as PKs atuais continuam).
create unique index social_posts_conta_rede_post_uidx on public.social_posts (conta_id, rede, post_id);
create unique index social_stories_conta_story_uidx  on public.social_stories (conta_id, story_id);
create index social_oauth_states_conta_idx on public.social_oauth_states (conta_id);

-- Bloqueio: o mesmo Instagram ou a mesma Página não pode estar conectado em duas contas ao mesmo tempo.
create unique index social_conexoes_ig_unico_uidx on public.social_conexoes (ig_user_id)
  where ig_user_id is not null and status <> 'revogado';
create unique index social_conexoes_pagina_unica_uidx on public.social_conexoes (fb_page_id)
  where fb_page_id is not null and status <> 'revogado';

-- Contas que o usuário logado pode ler.
create function hn_private.minhas_contas()
returns setof uuid
language sql stable security definer
set search_path = ''
as $$
  select c.id from public.social_contas c
  where c.workspace_id in (select hn_private.meus_workspaces());
$$;
revoke all on function hn_private.minhas_contas() from public, anon;
grant execute on function hn_private.minhas_contas() to authenticated, service_role;
