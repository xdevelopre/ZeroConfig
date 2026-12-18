# دیجی زیرو (Digi Zero)

فروشگاه اینترنتی فارسی و راست‌به‌چپ دیجی زیرو، متصل به پروژه مستقل Supabase. مسیر انتشار فعلی برای جلوگیری از شکستن لینک‌ها بدون تغییر باقی می‌ماند.

- Project URL: `urycbuj.supabase.co`
- Browser client uses only the public publishable key in `supabase-config.js`.
- Never put a Supabase secret or service-role key in this repository.

## Database
Schema migrations are in `supabase/migrations/`. Core tables:
- `profiles`: customer profile created 
- `services`: catalog; only active services are public.
- `orders`: authenticated customer requests; RLS restricts customers to their own orders.
- `admin_audit_logs`: restricted administrative event log table.
- `private.admin_users`: private allowlist of admin user IDs; not exposed through the Data API.

All exposed public tables have RLS enabled. Admin access is granted only by inserting a verified Auth user ID into `private.admin_users` using the Supabase SQL editor. Never allow users to self-assign this role.

## First admin setup
1. Open `https://xdevelopre.github.io/ZeroConfig/admin.html` after GitHub Pages is enabled.
2. Create an account with an email you control and verify it if email confirmation is enabled.
3. Obtain the Auth user UUID from Supabase Dashboard > Authentication > Users.
4. In Supabase SQL Editor, run:
   `insert into private.admin_users (user_id) values ('AUTH-USER-UUID');`
5. Sign out and sign back in to the admin page.

## Current limitations
- No payment gateway is connected. Customer submissions are requests only, not paid orders.
- No VPN credentials are generated or delivered automatically.
- Email delivery, password reset redirect URLs, and custom SMTP are not configured here.
- GitHub Pages must be enabled once in repository Settings > Pages > Build and deployment > Source: GitHub Actions if the workflow cannot enable it with its token.
