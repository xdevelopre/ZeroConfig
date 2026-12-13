-- RLS policies on public storefront tables call private.is_admin().
-- Permit the roles evaluating those policies to resolve and execute the
-- SECURITY DEFINER boolean helper, without granting direct access to
-- private.admin_users or any other private table.
GRANT USAGE ON SCHEMA private TO anon, authenticated;
GRANT EXECUTE ON FUNCTION private.is_admin() TO anon, authenticated;
