// Configuration publique (clé "anon" Supabase : lecture seule + fonctions protégées par clé)
export const SUPABASE_URL = "https://gbczckeiagevkmolwczd.supabase.co";
export const SUPABASE_ANON = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImdiY3pja2VpYWdldmttb2x3Y3pkIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTUyNDk5MTEsImV4cCI6MjExMDgyNTkxMX0.a7kidBSqfr3EKQ9MCRMhceYljDNmgasn9Zak-CuyTcA";
export const FONCTIONS_URL = SUPABASE_URL + "/functions/v1";
// Clé publique des notifications du navigateur (la clé privée reste côté serveur)
export const VAPID_PUBLIC = "BBc8g8EleEGCtv_CT2QodJrPLr9yEQhxlQRe96oExHUE9NCtOywaIE6vYcxZfr1u6tLRk8OIDSCj_5rI0Z47rtI";
