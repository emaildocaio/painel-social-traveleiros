-- Hey Ninja · Fase 1 · 04 — leitura por membro (RLS) e hn_feed() do usuário logado.
--
-- Modelo: authenticated só LÊ, e só o que pertence aos seus workspaces. Ninguém escreve
-- direto pela API (escritas passam por Edge Functions com service role).
-- Sem grant e sem policy (só service role): social_conexoes (tokens), social_oauth_states,
-- social_config, social_sync_estado. anon: nenhum acesso.
-- O social_feed(senha) continua funcionando em paralelo até a Fase 4.

-- ---------------------------------------------------------------- grants de leitura
revoke all on public.social_contas, public.social_conexoes, public.social_oauth_states,
              public.social_perfis_hist, public.social_posts, public.social_stories,
              public.social_metricas_diarias, public.social_sync_estado, public.social_coletas_log,
              public.social_config, public.social_planos
  from public, anon, authenticated;

grant select on public.hn_workspaces, public.hn_membros, public.hn_planos_assinatura,
                public.hn_convites, public.hn_admins_plataforma to authenticated;
-- social_contas sem a coluna painel_chave_hash (hash da senha antiga).
grant select (id, slug, nome, fb_page_id, ig_username, ativo, criado_em, workspace_id)
  on public.social_contas to authenticated;
grant select on public.social_posts, public.social_stories, public.social_metricas_diarias,
                public.social_perfis_hist, public.social_planos, public.social_coletas_log
  to authenticated;

-- ---------------------------------------------------------------- policies
create policy hn_workspaces_leitura on public.hn_workspaces for select to authenticated
  using (id in (select hn_private.meus_workspaces()));
create policy hn_membros_leitura on public.hn_membros for select to authenticated
  using (workspace_id in (select hn_private.meus_workspaces()));
create policy hn_planos_leitura on public.hn_planos_assinatura for select to authenticated
  using (workspace_id in (select hn_private.meus_workspaces()));
create policy hn_convites_leitura on public.hn_convites for select to authenticated
  using ((select hn_private.eh_admin()));
create policy hn_admins_leitura on public.hn_admins_plataforma for select to authenticated
  using (user_id = (select auth.uid()));

create policy social_contas_leitura on public.social_contas for select to authenticated
  using (workspace_id in (select hn_private.meus_workspaces()));

create policy social_posts_leitura on public.social_posts for select to authenticated
  using (conta_id in (select hn_private.minhas_contas()));
create policy social_stories_leitura on public.social_stories for select to authenticated
  using (conta_id in (select hn_private.minhas_contas()));
create policy social_metricas_leitura on public.social_metricas_diarias for select to authenticated
  using (conta_id in (select hn_private.minhas_contas()));
create policy social_perfis_leitura on public.social_perfis_hist for select to authenticated
  using (conta_id in (select hn_private.minhas_contas()));
create policy social_planos_leitura on public.social_planos for select to authenticated
  using (conta_id in (select hn_private.minhas_contas()));
create policy social_coletas_log_leitura on public.social_coletas_log for select to authenticated
  using (conta_id in (select hn_private.minhas_contas()));

-- ---------------------------------------------------------------- status da conexão (sem tokens)
create function hn_private.status_conexao(p_conta uuid)
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'status', coalesce(cx.status, 'pendente'),
    'provedor', cx.provedor,
    'ig_username', cx.ig_username, 'fb_page_nome', cx.fb_page_nome,
    'conectado_em', cx.conectado_em, 'verificado_em', cx.verificado_em,
    'ultimo_erro', cx.ultimo_erro)
  from (select p_conta as id) c
  left join public.social_conexoes cx on cx.conta_id = c.id
  where c.id in (select hn_private.minhas_contas());
$$;
revoke all on function hn_private.status_conexao(uuid) from public, anon;
grant execute on function hn_private.status_conexao(uuid) to authenticated, service_role;

-- ---------------------------------------------------------------- bloco por rede (respeita RLS)
create function hn_private.bloco_rede(p_conta uuid, p_rede text)
returns jsonb
language sql stable security invoker
set search_path = ''
as $$
  select jsonb_build_object(
    'perfil', (
      select to_jsonb(h) - 'conta_id' - 'id'
      from public.social_perfis_hist h
      where h.conta_id = p_conta and h.rede = p_rede
      order by h.coletado_em desc limit 1
    ),
    'historico', coalesce((
      select jsonb_agg(x order by x ->> 'data')
      from (
        select distinct on (date_trunc('day', h.coletado_em at time zone 'America/Sao_Paulo'))
          jsonb_build_object('data', h.coletado_em, 'seguidores', h.seguidores,
                             'seguindo', h.seguindo, 'publicacoes', h.publicacoes) as x
        from public.social_perfis_hist h
        where h.conta_id = p_conta and h.rede = p_rede
          and h.coletado_em > now() - interval '400 days'
        order by date_trunc('day', h.coletado_em at time zone 'America/Sao_Paulo'), h.coletado_em desc
      ) s
    ), '[]'::jsonb),
    'posts', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.post_id, 'tipo', p.tipo, 'tipo_produto', p.tipo_produto, 'legenda', p.legenda,
        'permalink', p.permalink, 'media_url', p.media_url, 'thumbnail_url', p.thumbnail_url,
        'publicado_em', p.publicado_em, 'curtidas', p.curtidas, 'comentarios', p.comentarios,
        'compartilhamentos', p.compartilhamentos, 'alcance', p.alcance, 'views', p.views,
        'salvos', p.salvos, 'interacoes', p.interacoes, 'cliques', p.cliques,
        'coletado_em', p.coletado_em) order by p.publicado_em desc)
      from public.social_posts p
      where p.conta_id = p_conta and p.rede = p_rede
    ), '[]'::jsonb),
    'stories', case when p_rede = 'instagram' then coalesce((
      select jsonb_agg(to_jsonb(s) - 'conta_id' - 'insights' order by s.publicado_em desc)
      from public.social_stories s
      where s.conta_id = p_conta and s.publicado_em > now() - interval '60 days'
    ), '[]'::jsonb) else '[]'::jsonb end,
    'metricas', coalesce((
      select jsonb_object_agg(m.metrica, m.serie)
      from (
        select metrica, jsonb_agg(jsonb_build_object('data', data, 'valor', valor) order by data) as serie
        from public.social_metricas_diarias
        where conta_id = p_conta and rede = p_rede and data > current_date - 120
        group by metrica
      ) m
    ), '{}'::jsonb)
  );
$$;
revoke all on function hn_private.bloco_rede(uuid, text) from public, anon;
grant execute on function hn_private.bloco_rede(uuid, text) to authenticated, service_role;

-- ---------------------------------------------------------------- feed do usuário logado
-- Mesmo JSON do social_feed (o painel muda o mínimo), mais a lista de contas visíveis.
-- SECURITY INVOKER: o RLS decide o que aparece. Sem p_conta, abre a 1ª conta dos
-- workspaces de que o usuário é membro. Sem conta nenhuma: conta = null (onboarding).
create function public.hn_feed(p_conta text default null)
returns jsonb
language plpgsql stable security invoker
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  c record;
  v_contas jsonb;
begin
  if v_uid is null then
    raise exception 'unauthorized' using errcode = '28000';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('slug', sc.slug, 'nome', sc.nome, 'workspace_id', sc.workspace_id)
                            order by sc.nome), '[]'::jsonb)
    into v_contas
    from public.social_contas sc where sc.ativo;

  select sc.id, sc.slug, sc.nome, sc.workspace_id into c
    from public.social_contas sc
   where sc.ativo and (p_conta is null or sc.slug = p_conta)
   order by exists (select 1 from public.hn_membros m
                     where m.workspace_id = sc.workspace_id and m.user_id = v_uid) desc,
            sc.criado_em
   limit 1;

  if c.id is null then
    if p_conta is not null then
      raise exception 'not found' using errcode = 'P0002';
    end if;
    return jsonb_build_object('atualizadoEm', now(), 'conta', null, 'contas', v_contas);
  end if;

  return jsonb_build_object(
    'atualizadoEm', now(),
    'conta', jsonb_build_object('slug', c.slug, 'nome', c.nome, 'workspace_id', c.workspace_id),
    'contas', v_contas,
    'conexao', hn_private.status_conexao(c.id),
    'ultimaColeta', (select max(l.finalizado_em) from public.social_coletas_log l
                      where l.conta_id = c.id and l.status in ('ok', 'parcial')),
    'instagram', hn_private.bloco_rede(c.id, 'instagram'),
    'facebook', hn_private.bloco_rede(c.id, 'facebook'),
    'plano', coalesce((
      select jsonb_agg(to_jsonb(pl) - 'conta_id' - 'criado_em' order by pl.dia, pl.ordem)
      from public.social_planos pl
      where pl.conta_id = c.id and pl.dia >= current_date - 7
    ), '[]'::jsonb)
  );
end;
$$;
revoke all on function public.hn_feed(text) from public, anon;
grant execute on function public.hn_feed(text) to authenticated;
