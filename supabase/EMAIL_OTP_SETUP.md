# تنظیم قالب کد ایمیل ZERO Config

ثبت‌نام و ورود مشتری و ورود مدیر از `supabase.auth.signInWithOtp` و سپس `verifyOtp({ type: 'email' })` استفاده می‌کنند. Supabase برای ثبت‌نام تازه از قالب **Confirm signup** و برای ورود کاربران موجود (از جمله پنل مدیر) از قالب **Magic Link** استفاده می‌کند. برای اینکه همه مسیرها کد شش‌رقمی بفرستند، هر دو قالب باید اصلاح شوند.

1. در داشبورد Supabase پروژه ZERO Config، وارد **Authentication → Email Templates** شوید.
2. قالب **Confirm signup** را باز کنید و Subject را «کد تأیید ثبت‌نام ZERO Config» بگذارید. محتوای HTML فایل `supabase/templates/confirmation.html` را در آن قرار دهید.
3. قالب **Magic Link** را باز کنید و Subject را «کد ورود ZERO Config» بگذارید. محتوای HTML فایل `supabase/templates/magic_link.html` را در آن قرار دهید.
4. هر دو قالب را ذخیره کنید و گزینهٔ تأیید ایمیل (Confirm email) را در تنظیمات Email Auth روشن نگه دارید.
5. در **Authentication → URL Configuration → Redirect URLs** این الگو را اضافه کنید تا لینک جایگزین هم به صفحه ثبت‌نام برگردد: `https://xdevelopre.github.io/ZeroConfig/**`

در هر دو قالب متغیر `{{ .Token }}` باید باقی بماند. اگر قالب هنوز از `{{ .ConfirmationURL }}` استفاده کند، ممکن است ایمیل به‌جای کد، لینک ارسال کند. اگر تأیید ایمیل غیرفعال باشد، ممکن است کاربر بدون دریافت ایمیل تأیید شود.

شماره تلفن در metadata حساب ذخیره می‌شود و به سرویس پیامک فرستاده نمی‌شود. پس از تأیید ایمیل، کاربر رمز عبور خودش را تعیین می‌کند.


## ورود پنل مدیریت

پنل مدیر فقط به ایمیل ثابت `xdeveloper.com@gmail.com` کد ورود می‌فرستد و با `shouldCreateUser: false` اجازه ساخت حساب جدید نمی‌دهد. پس از تأیید OTP، RPC سمت سرور `is_zero_config_admin()` عضویت همان کاربر را در `private.admin_users` بررسی می‌کند. قالب **Magic Link** باید حتماً از `{{ .Token }}` استفاده کند؛ پنل دیگر از رمز عبور یا لینک بازیابی استفاده نمی‌کند.
