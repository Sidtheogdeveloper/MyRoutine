import { createHandler } from "./handler.mjs";

Deno.serve(createHandler({
  supabaseUrl: Deno.env.get("SUPABASE_URL"),
  supabaseAnonKey: Deno.env.get("SUPABASE_ANON_KEY"),
  serviceRoleKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),
  nvidiaApiKey: Deno.env.get("NVIDIA_API_KEY"),
}));
