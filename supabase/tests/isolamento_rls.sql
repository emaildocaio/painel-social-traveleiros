-- Hey Ninja · teste de isolamento entre criadores (RLS).
-- Roda tudo dentro de um bloco que termina com RAISE EXCEPTION: o resultado vem na
-- mensagem de erro e NADA fica gravado (usuários, contas e posts de teste são desfeitos).
-- Uso: executar como postgres (SQL editor ou execute_sql). Resultado esperado: "falhas": [].
do $$
declare
  ua uuid := gen_random_uuid();
  ub uuid := gen_random_uuid();
  uadm uuid := gen_random_uuid();
  ucaio uuid := gen_random_uuid();
  wa uuid; wb uuid; ca uuid; cb uuid;
  v_trav uuid := (select id from public.social_contas where slug = 'traveleiros');
  r jsonb := '{}'::jsonb;
  falhas text[] := '{}';
  n int; j jsonb; t text;
  v_ma uuid; v_mb uuid; v_ta uuid; v_tb uuid; v_fa uuid; v_fb uuid;

begin
  -- ---------------- preparação (como postgres) ----------------
  insert into public.hn_convites (email, admin_plataforma) values ('admin@teste-hn.invalid', true);
  insert into auth.users (id, email, aud, role, raw_user_meta_data, created_at)
  values (ua, 'criador.a@teste-hn.invalid', 'authenticated', 'authenticated', '{"full_name":"Criador A"}', now()),
         (ub, 'criador.b@teste-hn.invalid', 'authenticated', 'authenticated', '{"full_name":"Criador B"}', now()),
         (uadm, 'admin@teste-hn.invalid', 'authenticated', 'authenticated', '{}', now());

  select workspace_id into wa from public.hn_membros where user_id = ua and papel = 'dono';
  select workspace_id into wb from public.hn_membros where user_id = ub and papel = 'dono';
  if wa is null or wb is null or wa = wb then falhas := falhas || 'gatilho não criou workspaces separados'; end if;

  insert into public.social_contas (slug, nome, workspace_id) values ('teste-a', 'Teste A', wa) returning id into ca;
  insert into public.social_contas (slug, nome, workspace_id) values ('teste-b', 'Teste B', wb) returning id into cb;
  insert into public.social_posts (conta_id, rede, post_id, legenda) values
    (ca, 'instagram', 'teste-a-1', 'post A1'), (ca, 'instagram', 'teste-a-2', 'post A2'),
    (cb, 'instagram', 'teste-b-1', 'post B1');
  insert into public.social_conexoes (conta_id, status, user_token, page_token, ig_user_id)
    values (cb, 'conectado', 'TOKEN-SECRETO-B', 'PAGE-SECRETO-B', 'ig-teste-b');

  -- Bloqueio: o mesmo Instagram não pode ficar ativo em duas contas
  begin
    insert into public.social_conexoes (conta_id, status, ig_user_id) values (ca, 'conectado', 'ig-teste-b');
    falhas := falhas || 'bloqueio: mesmo IG conectado em duas contas foi aceito';
  exception when unique_violation then r := r || '{"bloqueio_ig_duplicado":"recusado ✔"}';
  end;

  -- base de conhecimento: mídia/fila/transcrição/segmentos/falantes para A e B
  insert into public.hn_falantes (workspace_id, nome, tipo) values (wa, 'Apresentador A', 'apresentador') returning id into v_fa;
  insert into public.hn_falantes (workspace_id, nome, tipo) values (wb, 'Apresentador B', 'apresentador') returning id into v_fb;
  insert into public.hn_midia (conta_id, rede, post_id, video_id) values (ca, 'facebook', 'teste-a-1', 'vid-a') returning id into v_ma;
  insert into public.hn_midia (conta_id, rede, post_id, video_id) values (cb, 'facebook', 'teste-b-1', 'vid-b') returning id into v_mb;
  insert into public.hn_fila_processamento (midia_id, conta_id, status) values (v_ma, ca, 'pendente'), (v_mb, cb, 'pendente');
  insert into public.hn_transcricoes (midia_id, conta_id, classe, texto_completo) values (v_ma, ca, 'fala', 'fala A') returning id into v_ta;
  insert into public.hn_transcricoes (midia_id, conta_id, classe, texto_completo) values (v_mb, cb, 'fala', 'fala B') returning id into v_tb;
  insert into public.hn_segmentos (transcricao_id, conta_id, ordem, inicio_s, fim_s, texto, falante_id) values
    (v_ta, ca, 0, 0, 1.5, 'oi A', v_fa), (v_tb, cb, 0, 0, 1.5, 'oi B', v_fb);

  -- ---------------- usuário A ----------------
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', json_build_object('sub', ua, 'role', 'authenticated')::text, true);

  select count(*) into n from public.social_contas;            r := r || jsonb_build_object('A_contas', n);
  if n <> 1 then falhas := falhas || 'A vê contas de outros'; end if;
  select count(*) into n from public.social_posts;             r := r || jsonb_build_object('A_posts', n);
  if n <> 2 then falhas := falhas || 'A vê posts que não são dele'; end if;
  select count(*) into n from public.social_posts where conta_id in (cb, v_trav);
  if n <> 0 then falhas := falhas || 'A vê posts de B/Traveleiros'; end if;
  select count(*) into n from public.hn_workspaces;            r := r || jsonb_build_object('A_workspaces', n);
  if n <> 1 then falhas := falhas || 'A vê workspaces de outros'; end if;
  -- base de conhecimento: A só enxerga o que é dele
  select count(*) into n from public.hn_midia;                 r := r || jsonb_build_object('A_midia', n);
  if n <> 1 then falhas := falhas || 'A vê mídia de outros'; end if;
  select count(*) into n from public.hn_fila_processamento;    r := r || jsonb_build_object('A_fila', n);
  if n <> 1 then falhas := falhas || 'A vê a fila de outros'; end if;
  select count(*) into n from public.hn_transcricoes;          r := r || jsonb_build_object('A_transcricoes', n);
  if n <> 1 then falhas := falhas || 'A vê transcrições de outros'; end if;
  select count(*) into n from public.hn_segmentos;             r := r || jsonb_build_object('A_segmentos', n);
  if n <> 1 then falhas := falhas || 'A vê segmentos de outros'; end if;
  select count(*) into n from public.hn_falantes;             r := r || jsonb_build_object('A_falantes', n);
  if n <> 1 then falhas := falhas || 'A vê falantes de outros'; end if;
  begin
    insert into public.hn_midia (conta_id, rede, video_id) values (ca, 'facebook', 'invasao-a');
    falhas := falhas || 'A conseguiu escrever em hn_midia';
  exception when insufficient_privilege then r := r || '{"A_escrita_midia":"sem permissão ✔"}';
  end;
  j := public.hn_feed();                                       r := r || jsonb_build_object('A_feed_conta', j -> 'conta' ->> 'slug');
  if j -> 'conta' ->> 'slug' <> 'teste-a' then falhas := falhas || 'hn_feed de A não abriu teste-a'; end if;
  begin
    perform public.hn_feed('teste-b');
    falhas := falhas || 'A abriu o feed de B';
  exception when sqlstate 'P0002' then r := r || '{"A_feed_de_B":"não encontrado ✔"}';
  end;
  begin
    perform public.hn_feed('traveleiros');
    falhas := falhas || 'A abriu o feed da Traveleiros';
  exception when sqlstate 'P0002' then r := r || '{"A_feed_traveleiros":"não encontrado ✔"}';
  end;
  begin
    select count(*) into n from public.social_conexoes;
    falhas := falhas || 'A leu social_conexoes (tokens)';
  exception when insufficient_privilege then r := r || '{"A_tokens":"sem permissão ✔"}';
  end;
  begin
    select count(*) into n from public.social_config;
    falhas := falhas || 'A leu social_config';
  exception when insufficient_privilege then r := r || '{"A_config":"sem permissão ✔"}';
  end;
  begin
    select painel_chave_hash into t from public.social_contas limit 1;
    falhas := falhas || 'A leu o hash da senha';
  exception when insufficient_privilege then r := r || '{"A_hash_senha":"sem permissão ✔"}';
  end;
  begin
    insert into public.social_posts (conta_id, rede, post_id) values (ca, 'instagram', 'invasao');
    falhas := falhas || 'A conseguiu escrever em social_posts';
  exception when insufficient_privilege then r := r || '{"A_escrita":"sem permissão ✔"}';
  end;
  begin
    perform public.social_bloco_rede(cb, 'instagram');
    falhas := falhas || 'A executou social_bloco_rede (SECURITY DEFINER) de B';
  exception when insufficient_privilege then r := r || '{"A_bloco_rede_antigo":"sem permissão ✔"}';
  end;

  -- ---------------- usuário B ----------------
  perform set_config('request.jwt.claims', json_build_object('sub', ub, 'role', 'authenticated')::text, true);
  select count(*) into n from public.social_posts;             r := r || jsonb_build_object('B_posts', n);
  if n <> 1 then falhas := falhas || 'B vê posts que não são dele'; end if;
  select count(*) into n from public.social_contas where id <> cb;
  if n <> 0 then falhas := falhas || 'B vê contas de outros'; end if;
  j := public.hn_feed();                                       r := r || jsonb_build_object('B_feed_conta', j -> 'conta' ->> 'slug', 'B_status_conexao', j -> 'conexao' ->> 'status');
  if j -> 'conta' ->> 'slug' <> 'teste-b' then falhas := falhas || 'hn_feed de B não abriu teste-b'; end if;
  if j::text like '%SECRETO%' then falhas := falhas || 'hn_feed vazou token'; end if;

  -- ---------------- admin da plataforma ----------------
  perform set_config('request.jwt.claims', json_build_object('sub', uadm, 'role', 'authenticated')::text, true);
  select count(*) into n from public.social_contas;            r := r || jsonb_build_object('admin_contas', n);
  if n < 4 then falhas := falhas || 'admin não vê todas as contas'; end if;

  -- ---------------- anon ----------------
  execute 'set local role anon';
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  foreach t in array array['social_posts','social_contas','hn_workspaces','hn_membros','social_conexoes','social_metricas_diarias','hn_midia','hn_fila_processamento','hn_transcricoes','hn_segmentos','hn_falantes'] loop
    begin
      execute format('select count(*) from public.%I', t) into n;
      falhas := falhas || ('anon leu ' || t);
    exception when insufficient_privilege then null;
    end;
  end loop;
  r := r || '{"anon_tabelas":"sem permissão ✔"}';
  begin
    perform public.hn_feed();
    falhas := falhas || 'anon executou hn_feed';
  exception when insufficient_privilege then r := r || '{"anon_hn_feed":"sem permissão ✔"}';
  end;

  -- ---------------- convite do Caio (1º login) ----------------
  execute 'set local role postgres';
  insert into auth.users (id, email, aud, role, created_at)
  values (ucaio, 'EmailDoCaio@gmail.com', 'authenticated', 'authenticated', now());
  select count(*) into n from public.hn_membros m join public.hn_workspaces w on w.id = m.workspace_id
   where m.user_id = ucaio and w.slug = 'traveleiros' and m.papel = 'dono';
  if n <> 1 then falhas := falhas || 'convite: Caio não virou dono da Traveleiros'; end if;
  select count(*) into n from public.hn_admins_plataforma where user_id = ucaio;
  if n <> 1 then falhas := falhas || 'convite: Caio não virou admin'; end if;
  select count(*) into n from public.hn_membros where user_id = ucaio;
  if n <> 1 then falhas := falhas || 'convite: Caio ganhou workspace extra'; end if;
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', json_build_object('sub', ucaio, 'role', 'authenticated')::text, true);
  j := public.hn_feed();
  r := r || jsonb_build_object('caio_feed_conta', j -> 'conta' ->> 'slug',
                               'caio_posts_ig', jsonb_array_length(j -> 'instagram' -> 'posts'),
                               'caio_posts_fb', jsonb_array_length(j -> 'facebook' -> 'posts'));
  if j -> 'conta' ->> 'slug' <> 'traveleiros' then falhas := falhas || 'feed do Caio não abriu a Traveleiros'; end if;

  raise exception 'RESULTADO %', jsonb_pretty(r || jsonb_build_object('falhas', to_jsonb(falhas)));
end;
$$;
