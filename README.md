# Digi Zero

فروشگاه اینترنتی دیجی‌زیرو با رابط فارسی/RTL و قابلیت توسعهٔ چندزبانه، کاتالوگ کالاهای فیزیکی و دیجیتال، فروشندگان، سفارش‌ها، دیدگاه‌ها، تبلیغات و گفت‌وگوی خریدار/فروشنده.

## معماری

- **Frontend:** GitHub Pages — https://xdevelopre.github.io/digizero/
- **Database / Auth / Realtime / Storage:** پروژهٔ مستقل Supabase موجود. مهاجرت‌ها در `supabase/migrations/` نگهداری می‌شوند؛ داده‌های موجود نباید با reset یا seed مخرب جایگزین شوند.
- **Shopping assistant:** Worker مستقل Cloudflare با نام `digizero-shopping-assistant` و آدرس `https://digizero-shopping-assistant.limochat-ai.workers.dev`. این سرویس به Worker لیموچت متصل نیست.
- **AI inference:** Cloudflare Workers AI binding با مدل `@cf/zai-org/glm-4.7-flash`. پاسخ‌ها و پیشنهادهای کالا باید فقط بر اساس کاتالوگ ارسالی فروشگاه باشند.

## Shopping assistant endpoints

- `GET /health` — بررسی سلامت Worker.
- `POST /chat` — دریافت پیام، history محدود و حداکثر ۳۰ محصول و برگرداندن پاسخ و حداکثر ۳ شناسهٔ کالای پیشنهادی.
- CORS در تنظیمات Worker به مبدأ `https://xdevelopre.github.io` محدود است. مقدار آن در `ALLOWED_ORIGINS` تنظیم می‌شود.
- کلیدها و secrets نباید در فایل‌های عمومی GitHub یا کد فرانت‌اند قرار گیرند.

برای استقرار با Wrangler از مسیر Worker:
```sh
npx wrangler deploy
```

## Verification

با هر push به شاخهٔ `main` این موارد بررسی می‌شوند:
- syntax اسکریپت‌های inline و Worker
- ظاهر موبایل و دسکتاپ، پنج لینک نوار پایین و تمام‌صفحه‌بودن دستیار
- مسیر دسته‌بندی و زیر‌دسته‌ها، تصاویر، تبلیغ 16:9، تعداد کالا و فرم دیدگاه
- endpoint سلامت Worker و یک درخواست واقعی دستیار خرید از مبدأ سایت

## Database safety

- مهاجرت‌های افزایشی فقط در صورت نیاز اجرا شوند.
- جداول، کاربران، سفارش‌ها، پرداخت‌ها و پیام‌های موجود حفظ شوند.
- هیچ service-role key یا رمز عبوری در کد عمومی قرار نگیرد.
