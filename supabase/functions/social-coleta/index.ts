// Coletor social (Instagram + Facebook) — equivalente aos fluxos n8n do Pelli,
// rodando dentro do Supabase e disparado pelo pg_cron.
//
// POST { conta?: "traveleiros", rotina: "diaria" | "stories" | "backfill" }
// Header obrigatório: x-cron-secret = social_config.cron_secret
//
//  diaria   → perfil IG/FB (snapshot), posts recentes (IG 30, FB 25) + insights,
//             métricas diárias da conta (30 dias) — roda 00h BRT
//  stories  → stories ativos do IG + insights (efêmeros 24h) — a cada 3h
//  backfill → pagina o histórico completo de posts (cursor salvo) e completa os
//             insights que faltam, dentro de um orçamento de tempo — a cada 15 min,
//             vira no-op quando termina
import { db, config, graph, GraphError, insightsTolerante, json, InsightValor } from "./meta.ts";
import type { SupabaseClient } from "npm:@supabase/supabase-js@2.45.4";

const ORCAMENTO_MS = 110_000; // margem sob o limite de ~150s da Edge Function
const inicio = () => Date.now();

type Conexao = {
  conta_id: string; slug: string;
  page_token: string; fb_page_id: string;
  ig_user_id: string | null;
};

const agora = () => new Date().toISOString();
const n = (v: unknown) => (typeof v === "number" ? v : null);

// ---------------- Instagram ----------------
const IG_MEDIA_FIELDS = "id,caption,media_type,media_product_type,media_url,permalink,thumbnail_url,timestamp,like_count,comments_count";

function igPostRow(c: Conexao, p: any) {
  return {
    conta_id: c.conta_id, rede: "instagram", post_id: p.id,
    tipo: p.media_type ?? null, tipo_produto: p.media_product_type ?? null,
    legenda: p.caption ?? null, permalink: p.permalink ?? null,
    media_url: p.media_url ?? null, thumbnail_url: p.thumbnail_url ?? null,
    publicado_em: p.timestamp ?? null,
    curtidas: n(p.like_count), comentarios: n(p.comments_count),
    coletado_em: agora(),
  };
}

async function igPerfil(sb: SupabaseClient, c: Conexao) {
  const p = await graph<any>(`/${c.ig_user_id}`, {
    fields: "username,name,followers_count,follows_count,media_count,profile_picture_url,biography,website",
  }, c.page_token);
  await sb.from("social_perfis_hist").insert({
    conta_id: c.conta_id, rede: "instagram", username: p.username, nome: p.name ?? p.username,
    seguidores: n(p.followers_count), seguindo: n(p.follows_count), publicacoes: n(p.media_count),
    foto_url: p.profile_picture_url ?? null, extra: { biografia: p.biography ?? null, site: p.website ?? null },
  });
}

const invalidasIg: Record<string, Set<string>> = {};
async function igInsightsPost(c: Conexao, post: { post_id: string; tipo: string | null; tipo_produto: string | null }) {
  const chave = `${post.tipo}/${post.tipo_produto}`;
  const inval = (invalidasIg[chave] ??= new Set());
  const m = await insightsTolerante(post.post_id, ["reach", "views", "saved", "shares", "total_interactions", "likes", "comments"], c.page_token, {}, inval);
  return insightRow(m, {
    alcance: m.reach?.valor, views: m.views?.valor, salvos: m.saved?.valor,
    compartilhamentos: m.shares?.valor, interacoes: m.total_interactions?.valor,
  });
}

async function igPostsRecentes(sb: SupabaseClient, c: Conexao, limite = 30) {
  const r = await graph<{ data: any[] }>(`/${c.ig_user_id}/media`, { fields: IG_MEDIA_FIELDS, limit: limite }, c.page_token);
  const rows = (r.data ?? []).map((p) => igPostRow(c, p));
  if (rows.length) await sb.from("social_posts").upsert(rows, { onConflict: "rede,post_id" });
  let comInsights = 0;
  for (const row of rows) {
    const ins = await igInsightsPost(c, row);
    await sb.from("social_posts").update(ins).eq("rede", "instagram").eq("post_id", row.post_id);
    comInsights++;
  }
  return { posts: rows.length, insights: comInsights };
}

async function igStories(sb: SupabaseClient, c: Conexao) {
  const r = await graph<{ data: any[] }>(`/${c.ig_user_id}/stories`, {
    fields: "id,media_type,media_url,thumbnail_url,permalink,timestamp",
  }, c.page_token);
  const inval = new Set<string>();
  let total = 0;
  for (const s of r.data ?? []) {
    const m = await insightsTolerante(s.id, ["reach", "views", "replies", "shares", "total_interactions"], c.page_token, {}, inval);
    await sb.from("social_stories").upsert({
      conta_id: c.conta_id, story_id: s.id, tipo: s.media_type ?? null, publicado_em: s.timestamp ?? null,
      permalink: s.permalink ?? null, media_url: s.media_url ?? null, thumbnail_url: s.thumbnail_url ?? null,
      alcance: m.reach?.valor ?? null, views: m.views?.valor ?? null, respostas: m.replies?.valor ?? null,
      compartilhamentos: m.shares?.valor ?? null, interacoes: m.total_interactions?.valor ?? null,
      insights: brutos(m), coletado_em: agora(),
    }, { onConflict: "story_id" });
    total++;
  }
  return { stories: total };
}

async function igMetricasConta(sb: SupabaseClient, c: Conexao) {
  const hoje = Math.floor(Date.now() / 1000);
  const rows: any[] = [];
  // Séries diárias (até 30 dias): alcance e novos seguidores
  const serie = await insightsTolerante(c.ig_user_id!, ["reach", "follower_count"], c.page_token, {
    period: "day", since: hoje - 29 * 86400, until: hoje,
  }, new Set());
  for (const m of Object.values(serie)) {
    for (const p of m.serie ?? []) {
      if (!p.data) continue;
      rows.push({ conta_id: c.conta_id, rede: "instagram", metrica: m.name, data: diaAnterior(p.data), valor: p.valor, coletado_em: agora() });
    }
  }
  // Totais de ontem (métricas que só existem como total_value)
  const ontemIni = hoje - (hoje % 86400) - 86400 + 3 * 3600; // 00h BRT de ontem
  const tot = await insightsTolerante(c.ig_user_id!, ["views", "accounts_engaged", "total_interactions", "profile_views", "website_clicks", "likes", "comments", "shares", "saves"], c.page_token, {
    period: "day", metric_type: "total_value", since: ontemIni, until: ontemIni + 86400,
  }, new Set());
  const ontem = new Date((ontemIni) * 1000).toISOString().slice(0, 10);
  for (const m of Object.values(tot)) rows.push({ conta_id: c.conta_id, rede: "instagram", metrica: m.name, data: ontem, valor: m.valor, coletado_em: agora() });
  if (rows.length) await sb.from("social_metricas_diarias").upsert(rows, { onConflict: "conta_id,rede,metrica,data" });
  return { metricas: rows.length };
}

// ---------------- Facebook ----------------
const FB_POST_FIELDS = "id,message,created_time,permalink_url,full_picture,status_type,attachments{media_type,type,target},shares,reactions.summary(total_count).limit(0),comments.summary(total_count).limit(0)";

// Primeiro valor positivo (corrige o alcance do FB: a Meta devolve 0 para métrica
// descontinuada; 0 é ausência, não alcance real → grava null).
function primeiroPositivo(...vals: (number | null | undefined)[]): number | null {
  for (const v of vals) if (typeof v === "number" && v > 0) return v;
  return null;
}

function fbTipo(p: any): string {
  const a = p.attachments?.data?.[0];
  const t = (a?.media_type ?? a?.type ?? "").toLowerCase();
  if (t.includes("album")) return "CAROUSEL_ALBUM";
  if (t.includes("video") || t.includes("reel")) return "VIDEO";
  if (t.includes("photo") || t.includes("image")) return "IMAGE";
  if (t.includes("link") || t.includes("share")) return "LINK";
  return p.full_picture ? "IMAGE" : "TEXT";
}

function fbPostRow(c: Conexao, p: any) {
  return {
    conta_id: c.conta_id, rede: "facebook", post_id: p.id,
    tipo: fbTipo(p), tipo_produto: p.status_type ?? null,
    legenda: p.message ?? null, permalink: p.permalink_url ?? null,
    media_url: p.full_picture ?? null, thumbnail_url: p.full_picture ?? null,
    publicado_em: p.created_time ?? null,
    curtidas: n(p.reactions?.summary?.total_count), comentarios: n(p.comments?.summary?.total_count),
    compartilhamentos: n(p.shares?.count) ?? 0,
    coletado_em: agora(),
  };
}

async function fbPerfil(sb: SupabaseClient, c: Conexao) {
  const p = await graph<any>(`/${c.fb_page_id}`, {
    fields: "id,name,username,fan_count,followers_count,link,picture{url},about,category",
  }, c.page_token);
  await sb.from("social_perfis_hist").insert({
    conta_id: c.conta_id, rede: "facebook", username: p.username ?? null, nome: p.name,
    seguidores: n(p.followers_count) ?? n(p.fan_count), seguindo: null, publicacoes: null,
    foto_url: p.picture?.data?.url ?? null,
    extra: { curtidas_pagina: p.fan_count ?? null, link: p.link ?? null, sobre: p.about ?? null, categoria: p.category ?? null },
  });
}

// A Meta trocou "impressions" por "media views" nas Páginas (nov/2025) — pedimos
// as duas famílias e usamos o que vier.
const FB_POST_METRICAS = [
  "post_total_media_view_unique", "post_media_view", "post_impressions_unique", "post_impressions",
  "post_clicks", "post_reactions_by_type_total", "post_video_views",
];
const invalidasFb: Record<string, Set<string>> = {};
async function fbInsightsPost(c: Conexao, post: { post_id: string; tipo: string | null; publicado_em?: string | null }) {
  // A Meta só guarda insights de posts de Página por ~2 anos
  if (post.publicado_em && Date.now() - new Date(post.publicado_em).getTime() > 730 * 86400_000) return insightRow({}, {});
  const inval = (invalidasFb[post.tipo ?? "?"] ??= new Set());
  const m = await insightsTolerante(post.post_id, FB_POST_METRICAS, c.page_token, {}, inval);
  const row = insightRow(m, {
    views: m.post_media_view?.valor ?? m.post_video_views?.valor ?? m.post_impressions?.valor,
    cliques: m.post_clicks?.valor,
  });
  // 0 de alcance = métrica descontinuada → ausência, grava null (não 0).
  row.alcance = primeiroPositivo(m.post_total_media_view_unique?.valor, m.post_impressions_unique?.valor);
  return row;
}

// Vídeos/Reels de Página: as métricas só existem em /{video-id}/video_insights (confirmado na
// Etapa A, sem precisar de pages_manage_engagement). Reel não tem alcance no nível de post → null.
// Uma única chamada com todas as métricas (sem o insightsTolerante, que usaria /insights e cairia
// no modo "uma por vez"). Reproduções/tempo são números; reações e ações sociais vêm como objeto
// (ex.: {REACTION_LIKE:149, REACTION_LOVE:6} e {COMMENT:5, SHARE:2}).
const FB_REEL_METRICAS = [
  "fb_reels_total_plays", "post_video_avg_time_watched", "post_video_view_time",
  "post_video_likes_by_reaction_type", "post_video_social_actions",
];
async function fbVideoInsights(c: Conexao, videoId: string, publicado_em?: string | null) {
  // IMPORTANTE: as métricas de Reel ficam em /{video}/video_insights, NÃO em /{video}/insights
  // (por isso não usamos o insightsTolerante aqui). Uma única chamada, sem fallback.
  const raw: Record<string, unknown> = {};
  let bruto: unknown = null;
  try {
    const r = await graph<{ data: any[] }>(`/${videoId}/video_insights`, { metric: FB_REEL_METRICAS.join(",") }, c.page_token);
    bruto = r.data;
    for (const d of r.data ?? []) {
      const vs = Array.isArray(d.values) ? d.values : [];
      raw[d.name] = vs.length ? vs[vs.length - 1].value : null;
    }
  } catch (e) {
    // 10 = post sem dados; 100 = métrica não suportada p/ este vídeo → deixa vazio (não derruba)
    if (!(e instanceof GraphError) || (e.code !== 10 && e.code !== 100)) throw e;
  }
  const num = (v: unknown) => (typeof v === "number" ? v : null);
  const somaObj = (o: unknown) => (o && typeof o === "object"
    ? Object.values(o as Record<string, unknown>).reduce<number>((s, x) => s + (typeof x === "number" ? x : 0), 0)
    : null);
  const acoes = (raw.post_video_social_actions && typeof raw.post_video_social_actions === "object")
    ? raw.post_video_social_actions as Record<string, unknown> : {};
  const temDados = Object.keys(raw).length > 0;
  const velho = publicado_em ? Date.now() - new Date(publicado_em).getTime() > 730 * 86400_000 : false;
  const row: Record<string, unknown> = { alcance: null, insights: bruto }; // Reel: alcance ausente (null), nunca 0.
  // Só marca como "feito" (insights_em) se veio dado — ou se o vídeo é velho demais (>2 anos).
  // Vazio transitório fica pendente, e o backfill tenta de novo depois.
  if (temDados || velho) row.insights_em = agora();
  if (num(raw.fb_reels_total_plays) != null) row.reproducoes = num(raw.fb_reels_total_plays);
  if (num(raw.post_video_avg_time_watched) != null) row.tempo_medio_ms = num(raw.post_video_avg_time_watched);
  if (num(raw.post_video_view_time) != null) row.tempo_total_ms = num(raw.post_video_view_time);
  const curtidas = somaObj(raw.post_video_likes_by_reaction_type);
  if (curtidas != null) row.curtidas = curtidas;
  if (typeof acoes.COMMENT === "number") row.comentarios = acoes.COMMENT;
  if (typeof acoes.SHARE === "number") row.compartilhamentos = acoes.SHARE;
  return row;
}

// Vídeos do FB (fonte única): /video_reels paginado, chaveado pelo id do vídeo (video_id).
// Os crossposts de /videos (sem legenda e sem video_insights no FB) ficam de fora — o dado
// deles é do Instagram.
async function fbReels(sb: SupabaseClient, c: Conexao, t0: number, budgetMs = ORCAMENTO_MS * 0.9) {
  // Fonte ÚNICA dos vídeos do FB: /video_reels, paginado, chaveado pelo video_id (id do vídeo).
  // Evita o problema dos dois identificadores (/posts traz id composto; /video_reels, id puro):
  // aqui só grava o post + hn_midia por video_id; o video_insights entra no loop de pendentes.
  const permof = (v: any) => v.permalink_url ? `https://www.facebook.com${v.permalink_url}` : null;
  let url: string | null = `/${c.fb_page_id}/video_reels?fields=id,created_time,length,permalink_url,description&limit=50`;
  let lidos = 0, paginas = 0;
  while (url && Date.now() - t0 < budgetMs) {
    let r: any;
    try { r = await graph(url, {}, c.page_token); }
    catch (e) { if (e instanceof GraphError && e.code === 1) break; throw e; }
    const itens: any[] = r.data ?? [];
    lidos += itens.length; paginas++;
    if (itens.length) {
      await sb.from("social_posts").upsert(itens.map((v) => ({
        conta_id: c.conta_id, rede: "facebook", post_id: v.id, tipo: "VIDEO", tipo_produto: "reel",
        legenda: v.description ?? null, permalink: permof(v),
        publicado_em: v.created_time ?? null, coletado_em: agora(),
      })), { onConflict: "rede,post_id" });
      await sb.from("hn_midia").upsert(itens.map((v) => ({
        conta_id: c.conta_id, rede: "facebook", post_id: v.id, video_id: v.id,
        permalink: permof(v), duracao_s: v.length ?? null, atualizado_em: agora(),
      })), { onConflict: "conta_id,video_id" });
    }
    url = r.paging?.next ?? null;
  }
  return { lidos, paginas };
}

async function fbPostsRecentes(sb: SupabaseClient, c: Conexao, limite = 25) {
  // A Graph às vezes recusa lotes de posts de Página ("reduce the amount of data"): reduz e tenta de novo
  let r: { data: any[] } = { data: [] };
  for (;;) {
    try { r = await graph<{ data: any[] }>(`/${c.fb_page_id}/posts`, { fields: FB_POST_FIELDS, limit: limite }, c.page_token); break; }
    catch (e) { if (e instanceof GraphError && e.code === 1 && limite > 5) { limite = Math.max(5, Math.floor(limite / 2)); continue; } throw e; }
  }
  // Vídeos do FB vêm do /video_reels (fbReels, chaveado por video_id); aqui só fotos/álbuns/texto.
  const posts = (r.data ?? []).filter((p) => fbTipo(p) !== "VIDEO");
  const rows = posts.map((p) => fbPostRow(c, p));
  if (rows.length) await sb.from("social_posts").upsert(rows, { onConflict: "rede,post_id" });
  for (const p of posts) {
    const ins = await fbInsightsPost(c, fbPostRow(c, p));
    await sb.from("social_posts").update(ins).eq("rede", "facebook").eq("post_id", p.id);
  }
  const reels = await fbReels(sb, c, Date.now(), ORCAMENTO_MS * 0.5);
  return { posts: rows.length, reels };
}

const FB_PAGINA_METRICAS = [
  "page_follows", "page_daily_follows_unique", "page_daily_unfollows_unique", "page_post_engagements",
  "page_media_view", "page_total_media_view_unique", "page_impressions_unique", "page_views_total", "page_video_views",
];
async function fbMetricasPagina(sb: SupabaseClient, c: Conexao) {
  const hoje = Math.floor(Date.now() / 1000);
  const m = await insightsTolerante(c.fb_page_id, FB_PAGINA_METRICAS, c.page_token, {
    period: "day", since: hoje - 29 * 86400, until: hoje,
  }, new Set());
  const rows: any[] = [];
  for (const met of Object.values(m)) {
    for (const p of met.serie ?? []) {
      if (!p.data) continue;
      rows.push({ conta_id: c.conta_id, rede: "facebook", metrica: met.name, data: diaAnterior(p.data), valor: p.valor, coletado_em: agora() });
    }
  }
  if (rows.length) await sb.from("social_metricas_diarias").upsert(rows, { onConflict: "conta_id,rede,metrica,data" });
  return { metricas: rows.length };
}

// ---------------- utilidades ----------------
function brutos(m: Record<string, InsightValor>) {
  const o: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(m)) o[k] = v.bruto;
  return o;
}
function insightRow(m: Record<string, InsightValor>, campos: Record<string, number | null | undefined>) {
  const row: Record<string, unknown> = { insights: brutos(m), insights_em: agora() };
  for (const [k, v] of Object.entries(campos)) if (v !== undefined && v !== null) row[k] = v;
  return row;
}
// end_time da Meta marca o FIM do dia (meia-noite seguinte, horário do Pacífico) → dia de referência = véspera
function diaAnterior(endTime: string) {
  const d = new Date(endTime);
  d.setUTCDate(d.getUTCDate() - 1);
  return d.toISOString().slice(0, 10);
}

async function estado(sb: SupabaseClient, c: Conexao, rede: string) {
  const { data } = await sb.from("social_sync_estado").select("cursor, completo")
    .eq("conta_id", c.conta_id).eq("rede", rede).eq("rotina", "backfill_posts").maybeSingle();
  return data ?? { cursor: null, completo: false };
}
async function salvarEstado(sb: SupabaseClient, c: Conexao, rede: string, cursor: string | null, completo: boolean) {
  await sb.from("social_sync_estado").upsert({
    conta_id: c.conta_id, rede, rotina: "backfill_posts", cursor, completo, atualizado_em: agora(),
  }, { onConflict: "conta_id,rede,rotina" });
}

async function backfill(sb: SupabaseClient, c: Conexao, t0: number) {
  const res: Record<string, unknown> = {};
  // 1) Histórico de posts, página a página (cursor persistido)
  // Página do FB aceita lotes menores (a Graph recusa "reduce the amount of data" com 100)
  const redes: [string, string, string, (p: any) => any, number][] = [];
  if (c.ig_user_id) redes.push(["instagram", `/${c.ig_user_id}/media`, IG_MEDIA_FIELDS, (p) => igPostRow(c, p), 50]);
  redes.push(["facebook", `/${c.fb_page_id}/posts`, FB_POST_FIELDS, (p) => fbPostRow(c, p), 25]);
  for (const [rede, path, fields, toRow, lote] of redes) {
    const st = await estado(sb, c, rede);
    if (st.completo) { res[`${rede}_posts`] = "completo"; continue; }
    let next: string | null = st.cursor;
    let paginas = 0, total = 0, limite = lote;
    while (Date.now() - t0 < ORCAMENTO_MS * 0.5) {
      let r: any;
      try {
        if (next) {
          const u = new URL(next);
          if (Number(u.searchParams.get("limit") ?? limite) > limite) u.searchParams.set("limit", String(limite));
          r = await graph(u.toString());
        } else {
          r = await graph(path, { fields, limit: limite }, c.page_token);
        }
      } catch (e) {
        // "Please reduce the amount of data" (code 1): pede lotes menores e tenta de novo
        if (e instanceof GraphError && e.code === 1 && limite > 5) { limite = Math.max(5, Math.floor(limite / 2)); continue; }
        throw e;
      }
      // Vídeos do FB saem pelo /video_reels (fbReels); no /posts, ignora vídeos (evita id composto).
      const linhasBrutas = (rede === "facebook") ? (r.data ?? []).filter((p: any) => fbTipo(p) !== "VIDEO") : (r.data ?? []);
      const rows = linhasBrutas.map(toRow);
      if (rows.length) await sb.from("social_posts").upsert(rows, { onConflict: "rede,post_id" });
      total += rows.length; paginas++;
      next = r.paging?.next ?? null;
      await salvarEstado(sb, c, rede, next, !next);
      if (!next) break;
    }
    res[`${rede}_posts`] = { paginas, total, limite, completo: paginas > 0 && !next };
  }
  // 1b) Vídeos do FB: /video_reels paginado (chaveado por video_id). O video_insights vem no passo 2.
  res.fb_reels = await fbReels(sb, c, t0, ORCAMENTO_MS * 0.6);
  // 2) Insights pendentes (mais recentes primeiro), até acabar o orçamento
  let feitos = 0;
  while (Date.now() - t0 < ORCAMENTO_MS) {
    const { data: pend } = await sb.from("social_posts").select("post_id, rede, tipo, tipo_produto, publicado_em")
      .eq("conta_id", c.conta_id).is("insights_em", null).order("publicado_em", { ascending: false }).limit(25);
    if (!pend?.length) break;
    for (const p of pend) {
      if (Date.now() - t0 >= ORCAMENTO_MS) break;
      if (p.rede === "instagram" && !c.ig_user_id) continue;
      let ins;
      if (p.rede === "instagram") {
        ins = await igInsightsPost(c, p);
      } else if (p.tipo === "VIDEO") {
        // vídeo FB: o post_id JÁ é o id do vídeo (via /video_reels) → video_insights direto.
        ins = await fbVideoInsights(c, p.post_id, p.publicado_em);
      } else {
        ins = await fbInsightsPost(c, p);
      }
      await sb.from("social_posts").update(ins).eq("rede", p.rede).eq("post_id", p.post_id);
      feitos++;
    }
  }
  const { count } = await sb.from("social_posts").select("post_id", { count: "exact", head: true })
    .eq("conta_id", c.conta_id).is("insights_em", null);
  res.insights_feitos = feitos;
  res.insights_pendentes = count ?? 0;
  return res;
}

// ---------------- orquestração ----------------
async function rodar(sb: SupabaseClient, c: Conexao, rotina: string) {
  const t0 = inicio();
  const { data: log } = await sb.from("social_coletas_log").insert({ conta_id: c.conta_id, rotina }).select("id").single();
  const detalhe: Record<string, unknown> = {};
  const erros: string[] = [];
  const etapa = async (nome: string, fn: () => Promise<unknown>) => {
    try { detalhe[nome] = await fn(); }
    catch (e) {
      const msg = e instanceof GraphError ? `${e.code ?? ""} ${e.message}` : String(e);
      erros.push(`${nome}: ${msg}`);
      // 190 = token inválido/revogado → marca a conexão
      if (e instanceof GraphError && e.code === 190) {
        await sb.from("social_conexoes").update({ status: "erro", ultimo_erro: msg, atualizado_em: agora() }).eq("conta_id", c.conta_id);
      }
    }
  };

  if (rotina === "diaria") {
    if (c.ig_user_id) {
      await etapa("ig_perfil", () => igPerfil(sb, c));
      await etapa("ig_posts", () => igPostsRecentes(sb, c));
      await etapa("ig_metricas", () => igMetricasConta(sb, c));
    }
    await etapa("fb_perfil", () => fbPerfil(sb, c));
    await etapa("fb_posts", () => fbPostsRecentes(sb, c));
    await etapa("fb_metricas", () => fbMetricasPagina(sb, c));
  } else if (rotina === "stories") {
    if (c.ig_user_id) await etapa("ig_stories", () => igStories(sb, c));
  } else if (rotina === "backfill") {
    await etapa("backfill", () => backfill(sb, c, t0));
  } else {
    erros.push(`rotina desconhecida: ${rotina}`);
  }

  const etapasOk = Object.keys(detalhe).length;
  const status = erros.length === 0 ? "ok" : etapasOk > 0 ? "parcial" : "erro";
  if (status !== "erro") {
    await sb.from("social_conexoes").update({ verificado_em: agora() }).eq("conta_id", c.conta_id).eq("status", "conectado");
  }
  await sb.from("social_coletas_log").update({
    finalizado_em: agora(), status, detalhe: { ...detalhe, erros, duracao_ms: Date.now() - t0 },
  }).eq("id", log!.id);
  return { conta: c.slug, rotina, status, detalhe, erros };
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "use POST" }, 405);
  const sb = db();
  const segredo = await config(sb, "cron_secret");
  if (!segredo || req.headers.get("x-cron-secret") !== segredo) return json({ error: "unauthorized" }, 401);

  const body = await req.json().catch(() => ({}));
  const rotina: string = body.rotina ?? "diaria";

  let q = sb.from("social_conexoes")
    .select("conta_id, page_token, fb_page_id, ig_user_id, status, social_contas!inner(slug, ativo)")
    .eq("status", "conectado").eq("social_contas.ativo", true);
  if (body.conta) q = q.eq("social_contas.slug", body.conta);
  const { data: conexoes, error } = await q;
  if (error) return json({ error: error.message }, 500);
  if (!conexoes?.length) return json({ ok: true, rotina, mensagem: "nenhuma conta conectada" });

  const resultados = [];
  for (const cx of conexoes as any[]) {
    resultados.push(await rodar(sb, {
      conta_id: cx.conta_id, slug: cx.social_contas.slug,
      page_token: cx.page_token, fb_page_id: cx.fb_page_id, ig_user_id: cx.ig_user_id,
    }, rotina));
  }
  return json({ ok: true, resultados });
});
