import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const SITE_ORIGIN = "https://snock637.github.io";
const REDIRECT_URI = "https://snock637.github.io/element-merge-lab/";
const ROBLOX_TOKEN_URL = "https://apis.roblox.com/oauth/v1/token";
const ROBLOX_USERINFO_URL = "https://apis.roblox.com/oauth/v1/userinfo";

const corsHeaders = {
  "Access-Control-Allow-Origin": SITE_ORIGIN,
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
  "Content-Type": "application/json",
};

function json(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), { status, headers: corsHeaders });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json(405, { error: "Method not allowed" });

  const origin = req.headers.get("origin");
  if (origin !== SITE_ORIGIN) return json(403, { error: "Origin not allowed" });

  const authorization = req.headers.get("authorization") || "";
  const bearer = authorization.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!bearer) return json(401, { error: "Sign in to Element Merge Lab first" });

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const robloxClientId = Deno.env.get("ROBLOX_CLIENT_ID");
  const robloxClientSecret = Deno.env.get("ROBLOX_CLIENT_SECRET");
  if (!supabaseUrl || !supabaseAnonKey || !robloxClientId || !robloxClientSecret) {
    return json(500, { error: "Roblox linking backend is not configured yet" });
  }

  const supabase = createClient(supabaseUrl, supabaseAnonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: userData, error: userError } = await supabase.auth.getUser(bearer);
  if (userError || !userData.user) return json(401, { error: "Your Element Merge Lab session is invalid. Sign in again." });

  let body: { code?: unknown; code_verifier?: unknown; redirect_uri?: unknown };
  try {
    body = await req.json();
  } catch {
    return json(400, { error: "Invalid request body" });
  }

  const code = typeof body.code === "string" ? body.code : "";
  const verifier = typeof body.code_verifier === "string" ? body.code_verifier : "";
  if (!code || code.length > 4096 || !/^[A-Za-z0-9._~-]{43,128}$/.test(verifier)) {
    return json(400, { error: "Missing or invalid OAuth code or PKCE verifier" });
  }
  if (body.redirect_uri !== REDIRECT_URI) return json(400, { error: "Redirect URL does not match the configured app" });

  const tokenBody = new URLSearchParams({
    grant_type: "authorization_code",
    code,
    code_verifier: verifier,
    client_id: robloxClientId,
    client_secret: robloxClientSecret,
    redirect_uri: REDIRECT_URI,
  });

  let accessToken = "";
  try {
    const tokenResponse = await fetch(ROBLOX_TOKEN_URL, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: tokenBody,
    });
    if (!tokenResponse.ok) {
      const responseText = await tokenResponse.text();
      let providerError = "";
      let providerDescription = "";
      try {
        const providerBody = JSON.parse(responseText);
        providerError = typeof providerBody.error === "string" ? providerBody.error : "";
        providerDescription = typeof providerBody.error_description === "string" ? providerBody.error_description : "";
      } catch {
        // Do not expose an unstructured provider response to the browser.
      }
      const detail = providerError || `HTTP ${tokenResponse.status}`;
      const description = providerDescription ? `: ${providerDescription.slice(0, 180)}` : "";
      return json(400, { error: `Roblox token exchange failed (${detail})${description}` });
    }
    const tokenData = await tokenResponse.json();
    accessToken = typeof tokenData.access_token === "string" ? tokenData.access_token : "";
  } catch {
    return json(502, { error: "Could not contact Roblox token service" });
  }
  if (!accessToken) return json(400, { error: "Roblox did not return an access token" });

  let robloxUser: Record<string, unknown>;
  try {
    const userResponse = await fetch(ROBLOX_USERINFO_URL, {
      headers: { Authorization: `Bearer ${accessToken}` },
    });
    if (!userResponse.ok) return json(502, { error: "Could not verify the Roblox account" });
    robloxUser = await userResponse.json();
  } catch {
    return json(502, { error: "Could not contact Roblox profile service" });
  }

  const robloxId = typeof robloxUser.sub === "string" ? robloxUser.sub : "";
  const username = typeof robloxUser.preferred_username === "string"
    ? robloxUser.preferred_username
    : (typeof robloxUser.nickname === "string" ? robloxUser.nickname : "");
  const displayName = typeof robloxUser.name === "string" ? robloxUser.name : username;
  const profileUrl = typeof robloxUser.profile === "string" ? robloxUser.profile : "";
  if (!/^\d+$/.test(robloxId) || !username) return json(502, { error: "Roblox returned incomplete profile information" });

  const { error: saveError } = await supabase.from("roblox_links").upsert({
    user_id: userData.user.id,
    roblox_user_id: robloxId,
    username,
    display_name: displayName,
    profile_url: profileUrl || null,
    linked_at: new Date().toISOString(),
  }, { onConflict: "user_id" });

  if (saveError) {
    if (saveError.code === "23505") return json(409, { error: "That Roblox account is already linked to another Element Merge Lab account" });
    return json(500, { error: "Could not save the Roblox link. Check the database migration and permissions." });
  }

  // Access and refresh tokens are deliberately not stored; this feature only links identity.
  return json(200, {
    linked: true,
    roblox_user_id: robloxId,
    username,
    display_name: displayName,
    profile_url: profileUrl,
  });
});
