# Roblox account linking setup

The public site contains the Roblox authorization-code + PKCE client flow. The Roblox client secret is never placed in the website source.

## 1. Register the redirect URL in Roblox

Add this exact Redirect URL to the Roblox OAuth app:

`https://snock637.github.io/element-merge-lab/`

Keep the `openid` and `profile` scopes and Account Linking Tools category. The app can remain unpublished for private testing within Roblox's stated user limit.

## 2. Create the database table

In the Supabase project SQL Editor, run the contents of:

`supabase/migrations/20270101000100_roblox_links.sql`

The table stores only the Roblox user ID, username, display name, profile URL, and link timestamp. It does not store OAuth tokens.

## 3. Deploy the Edge Function

In Supabase Dashboard, open Edge Functions and create a function named:

`roblox-oauth-complete`

Use the source in:

`supabase/functions/roblox-oauth-complete/index.ts`

Keep JWT verification enabled. The function checks the signed-in Supabase user before saving the Roblox identity.

## 4. Add Edge Function secrets

In the Supabase project's Edge Function Secrets, add:

- `ROBLOX_CLIENT_ID`: the Roblox app's Client ID.
- `ROBLOX_CLIENT_SECRET`: the current Roblox app secret.

Supabase injects `SUPABASE_URL` and `SUPABASE_ANON_KEY` into Edge Functions. Do not add the Roblox secret to GitHub, website JavaScript, chat, or screenshots.

## 5. Finish the Roblox app settings

Ensure the Redirect URL exactly matches step 1. The website uses the scopes `openid profile`. Save the settings. Publishing for public use is not required for private testing.

## 6. Test

Sign in to Element Merge Lab, tap **Link Roblox**, approve the Roblox authorization screen, and return to the site. The Roblox username and user ID should appear next to the link control.

If the browser reports a function error, check that the database migration and Edge Function are deployed and that both Roblox secrets are set.
