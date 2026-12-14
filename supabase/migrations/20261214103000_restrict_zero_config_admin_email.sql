CREATE OR REPLACE FUNCTION private.is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT
    lower(coalesce((SELECT auth.jwt() ->> 'email'), '')) = 'xdeveloper.com@gmail.com'
    AND EXISTS (
      SELECT 1
      FROM private.admin_users AS a
      WHERE a.user_id = (SELECT auth.uid())
    );
$function$;
