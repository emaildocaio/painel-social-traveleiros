// Conexão Meta (Facebook Login for Business) — uma autorização cobre a Página do
// Facebook e o Instagram profissional vinculado a ela.
//
//  GET ?conta=traveleiros          → cria state e redireciona para o diálogo da Meta
//  GET ?code=...&state=...         → callback: troca o code por token longo, acha a
//                                    Página + IG, grava em social_conexoes e volta
//                                    para o painel com ?conexao=ok|erro
//  POST {conta, senha, user_token}  → conexão manual: token de usuário gerado no
//                                    Graph API Explorer (alternativa quando o Login
//                                    for Business exige verificação da empresa).
//                                    Autenticado pela senha do painel.
//
// Secrets necessários (Edge Functions → Secrets): META_APP_ID, META_APP_SECRET.
// Opcional: META_LOGIN_CONFIG_ID (configuração do Facebook Login for Business).
import { db, config, graph, GraphError, GRAPH_VERSION } from "./meta.ts";
import type { SupabaseClient } from "npm:@supabase/supabase-js@2.45.4";

const ESCOPOS = [
  "pages_show_list",
  "pages_read_engagement",
  "pages_read_user_content",
  "read_insights",
  "instagram_basic",
  "instagram_manage_insights",
  "business_management",
];

function voltar(painel: string, params: Record<string, string>) {
  const u = new URL(painel);
  for (const [k, v] of Object.entries(params)) u.searchParams.set(k, v.slice(0, 700));
  return Response.redirect(u.toString(), 302);
}

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "content-type, apikey, authorization, x-client-info",
};
const jsonCors = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });

type Conta = { id: string; slug: string; fb_page_id: string | null; ig_username: string | null };
type Resultado = { ok: true; ig: string; fb: string } | { ok: false; motivo: string };

/** A partir de um token de usuário (curto ou longo): token longo → Página + IG → grava → 1ª coleta. */
async function concluirConexao(sb: SupabaseClient, conta: Conta, tokenUsuario: string, appId: string, appSecret: string, provedor: string): Promise<Resultado> {
  const longo = await graph<{ access_token: string; expires_in?: number }>("/oauth/access_token", {
    grant_type: "fb_exchange_token", client_id: appId, client_secret: appSecret, fb_exchange_token: tokenUsuario,
  });
  const userToken = longo.access_token;
  const eu = await graph<{ id: string; name: string }>("/me", { fields: "id,name" }, userToken);
  const perms = await graph<{ data: { permission: string; status: string }[] }>("/me/permissions", {}, userToken);
  const escopos = perms.data.filter((p) => p.status === "granted").map((p) => p.permission);

  // Páginas que o usuário administra (page token derivado de token longo não expira)
  const contas = await graph<{ data: any[] }>("/me/accounts", {
    fields: "id,name,username,access_token,instagram_business_account{id,username}", limit: 100,
  }, userToken);
  const paginas = contas.data ?? [];
  let pagina = paginas.find((p) => p.id === conta.fb_page_id)
    ?? paginas.find((p) => p.instagram_business_account?.username?.toLowerCase() === (conta.ig_username ?? "").toLowerCase())
    ?? paginas.find((p) => `${p.name} ${p.username ?? ""}`.toLowerCase().includes(conta.slug));
  // Página de portfólio empresarial (acesso por tarefas) nem sempre vem em /me/accounts:
  // tenta buscar direto pelo ID esperado com o token do usuário.
  if (!pagina && conta.fb_page_id) {
    try {
      pagina = await graph<any>(`/${conta.fb_page_id}`, {
        fields: "id,name,username,access_token,instagram_business_account{id,username}",
      }, userToken);
      if (!pagina?.access_token) pagina = undefined;
    } catch { pagina = undefined; }
  }
  if (!pagina) {
    const nomes = paginas.map((p) => `${p.name} (${p.id})`).join(", ") || "nenhuma";
    // Diagnóstico: quais ativos a autorização realmente concedeu (granular_scopes)
    let concedidos = "";
    try {
      const dbg = await graph<any>("/debug_token", { input_token: userToken }, `${appId}|${appSecret}`);
      concedidos = (dbg.data?.granular_scopes ?? [])
        .map((g: any) => `${g.scope}:${(g.target_ids ?? ["todos"]).join("/")}`).join("; ");
    } catch { /* diagnóstico é opcional */ }
    console.log("pagina_nao_encontrada", { esperado: conta.fb_page_id, nomes, concedidos });
    return { ok: false, motivo: `A Página da conta não veio na autorização (vieram: ${nomes}). Reconecte e marque a Página na tela da Meta.${concedidos ? ` [concedido: ${concedidos}]` : ""}` };
  }
  // Garante o IG vinculado (às vezes só aparece consultando a página com o page token)
  let ig = pagina.instagram_business_account;
  if (!ig) {
    const pg = await graph<any>(`/${pagina.id}`, { fields: "instagram_business_account{id,username}" }, pagina.access_token);
    ig = pg.instagram_business_account;
  }

  await sb.from("social_conexoes").upsert({
    conta_id: conta.id,
    provedor,
    fb_user_id: eu.id,
    fb_user_nome: eu.name,
    user_token: userToken,
    user_token_expira_em: longo.expires_in ? new Date(Date.now() + longo.expires_in * 1000).toISOString() : null,
    fb_page_id: pagina.id,
    fb_page_nome: pagina.name,
    page_token: pagina.access_token,
    ig_user_id: ig?.id ?? null,
    ig_username: ig?.username ?? null,
    escopos,
    status: "conectado",
    ultimo_erro: ig ? null : "Instagram não vinculado à Página — só o Facebook será coletado",
    conectado_em: new Date().toISOString(),
    verificado_em: new Date().toISOString(),
    atualizado_em: new Date().toISOString(),
  }, { onConflict: "conta_id" });

  // Reinicia o backfill histórico e dispara a 1ª coleta em segundo plano
  await sb.from("social_sync_estado").delete().eq("conta_id", conta.id);
  const segredo = await config(sb, "cron_secret");
  const coleta = (rotina: string) =>
    fetch(`${Deno.env.get("SUPABASE_URL")}/functions/v1/social-coleta`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-cron-secret": segredo ?? "" },
      body: JSON.stringify({ conta: conta.slug, rotina }),
    }).catch(() => null);
  // @ts-ignore EdgeRuntime existe no runtime do Supabase
  EdgeRuntime.waitUntil(coleta("diaria").then(() => coleta("stories")).then(() => coleta("backfill")));

  return { ok: true, ig: ig?.username ?? "", fb: pagina.name };
}

async function registrarErro(sb: SupabaseClient, contaId: string, motivo: string) {
  await sb.from("social_conexoes").upsert(
    { conta_id: contaId, status: "erro", ultimo_erro: motivo, atualizado_em: new Date().toISOString() },
    { onConflict: "conta_id" },
  );
}

const msgErro = (e: unknown) => (e instanceof GraphError ? `Meta: ${e.message}` : String(e)).slice(0, 300);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });
  const url = new URL(req.url);
  const sb = db();
  const appId = Deno.env.get("META_APP_ID");
  const appSecret = Deno.env.get("META_APP_SECRET");

  // ---------- 0) Conexão manual por token (Graph API Explorer) ----------
  if (req.method === "POST") {
    const body = await req.json().catch(() => ({}));
    const slug = String(body.conta ?? "").trim();
    const { data: senhaOk } = await sb.rpc("social_validar_senha", { p_conta: slug, p_key: String(body.senha ?? "") });
    if (!senhaOk) return jsonCors({ ok: false, motivo: "senha do painel inválida" }, 401);
    if (!appId || !appSecret) return jsonCors({ ok: false, motivo: "App Meta não configurado (META_APP_ID/META_APP_SECRET)" }, 500);
    const token = String(body.user_token ?? "").trim();
    if (token.length < 50) return jsonCors({ ok: false, motivo: "token vazio ou incompleto" }, 400);
    const { data: conta } = await sb.from("social_contas").select("id, slug, fb_page_id, ig_username").eq("slug", slug).single();
    try {
      const r = await concluirConexao(sb, conta as Conta, token, appId, appSecret, "graph_api_explorer");
      if (!r.ok) await registrarErro(sb, conta!.id, r.motivo);
      return jsonCors(r, r.ok ? 200 : 422);
    } catch (e) {
      const motivo = msgErro(e);
      await registrarErro(sb, conta!.id, motivo);
      return jsonCors({ ok: false, motivo }, 422);
    }
  }

  const painel = (await config(sb, "painel_url")) ?? "https://emaildocaio.github.io/";
  const redirectUri = `${Deno.env.get("SUPABASE_URL")}/functions/v1/social-meta-oauth`;

  if (!appId || !appSecret) {
    return voltar(painel, { conexao: "erro", motivo: "App Meta não configurado (META_APP_ID/META_APP_SECRET)" });
  }

  const code = url.searchParams.get("code");
  const state = url.searchParams.get("state");
  const erroMeta = url.searchParams.get("error_description") ?? url.searchParams.get("error");

  // ---------- 1) Início do fluxo ----------
  if (!code && !state) {
    const slug = url.searchParams.get("conta") ?? "traveleiros";
    const { data: conta } = await sb.from("social_contas").select("id").eq("slug", slug).eq("ativo", true).maybeSingle();
    if (!conta) return voltar(painel, { conexao: "erro", motivo: "conta inexistente" });
    const st = crypto.randomUUID();
    await sb.from("social_oauth_states").insert({ state: st, conta_id: conta.id });
    const dialog = new URL(`https://www.facebook.com/${GRAPH_VERSION}/dialog/oauth`);
    dialog.searchParams.set("client_id", appId);
    dialog.searchParams.set("redirect_uri", redirectUri);
    dialog.searchParams.set("state", st);
    dialog.searchParams.set("response_type", "code");
    const configId = Deno.env.get("META_LOGIN_CONFIG_ID");
    if (configId) dialog.searchParams.set("config_id", configId);
    else dialog.searchParams.set("scope", ESCOPOS.join(","));
    // Força a tela de seleção de ativos de novo (senão a Meta reaproveita a escolha anterior)
    dialog.searchParams.set("auth_type", "rerequest");
    return Response.redirect(dialog.toString(), 302);
  }

  // ---------- 2) Callback ----------
  const { data: st } = await sb.from("social_oauth_states").select("conta_id, criado_em, usado_em").eq("state", state ?? "").maybeSingle();
  if (!st || st.usado_em || Date.now() - new Date(st.criado_em).getTime() > 30 * 60 * 1000) {
    return voltar(painel, { conexao: "erro", motivo: "link expirado — gere a conexão de novo" });
  }
  await sb.from("social_oauth_states").update({ usado_em: new Date().toISOString() }).eq("state", state!);
  const { data: conta } = await sb.from("social_contas").select("id, slug, fb_page_id, ig_username").eq("id", st.conta_id).single();

  const falhar = async (motivo: string) => {
    await registrarErro(sb, conta!.id, motivo);
    return voltar(painel, { conexao: "erro", motivo });
  };
  if (!code) return falhar(erroMeta ?? "autorização cancelada");

  try {
    // code → token curto; o resto (token longo, Página, IG, gravação) é comum ao fluxo manual
    const curto = await graph<{ access_token: string }>("/oauth/access_token", {
      client_id: appId, client_secret: appSecret, redirect_uri: redirectUri, code,
    });
    const r = await concluirConexao(sb, conta as Conta, curto.access_token, appId, appSecret, "facebook_login_business");
    if (!r.ok) return falhar(r.motivo);
    return voltar(painel, { conexao: "ok", ig: r.ig, fb: r.fb });
  } catch (e) {
    return falhar(msgErro(e));
  }
});
