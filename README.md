# Eco-Quiz Live (GitHub Pages + Supabase)

Eco Start-Up Club çempionatı. Server yoxdur: saytı **GitHub Pages** yayımlayır, məlumatı və qaydaları **Supabase** (Postgres) saxlayır.

## Quraşdırma (təxminən 15 dəqiqə)

### 1. Supabase
1. https://supabase.com saytında pulsuz layihə yaradın.
2. **SQL Editor** → `supabase/schema.sql` faylının məzmununu yapışdırıb **Run** edin.
3. Eyni yerdə `supabase/seed_questions.sql` faylını işə salın (120 sual — hər mərhələdə 30 sual).
4. **Admin PIN təyin edin** (SQL Editor-də; PIN təyin edilməyənə qədər admin girişi bağlıdır):
   ```sql
   update config set value = 'ÖZ-PİNİNİZ' where key = 'admin_pin';
   ```
5. **Project Settings → API** bölməsindən `Project URL` və `anon` (və ya `publishable`) açarını götürün. `service_role` açarını heç yerə yazmayın.

### 2. Sayt
1. `assets/config.js` faylında `SUPABASE_URL` və `SUPABASE_KEY` dəyərlərini yazın.
2. Bu qovluğu GitHub repozitoriyasına yükləyin.
3. Repo → **Settings → Pages** → Source: `Deploy from a branch`, branch `main`, qovluq `/ (root)`.
4. Bir neçə dəqiqə sonra ünvanlar hazırdır:
   - İştirakçı: `https://<istifadəçi>.github.io/<repo>/`
   - Admin: `.../admin.html`
   - Proyektor: `.../display.html`

> Anon açar ictimaidir və açıq olması normaldır. Cədvəllərə birbaşa giriş bağlıdır; hər şey yalnız kod/PIN yoxlayan funksiyalardan keçir.

## Tədbir günü axını
1. Admin paneldə **komandaları əlavə edin** (komanda adı, baş üzv, adi üzv). Hər nəfərə şəxsi kod, komandaya ümumi kod verilir. **Kodları çap edin** və ya CSV götürün.
2. **Mərhələyə keçid** bölməsindən 1/4 FINAL seçin → "Avtomatik keç" (8 komanda).
3. İştirakçılar kodla daxil olur. Proyektor `display.html`-dədir.
4. Hər sual: **Yarışı başlat / Növbəti sual** → 60 san → **Cavabı açıqla** → **Növbəti sual**. Mərhələ bitəndə **Siralamanı göstər → Növbəti mərhələ**.
5. İstənilən vaxt istənilən mərhələyə keçmək və iştirakçıları əl ilə seçmək mümkündür.

| Mərhələ | Format | Giriş kodu | Çat |
|---|---|---|---|
| 1/4 final | onlayn | hər nəfərin şəxsi kodu | açıq |
| 1/2 final, Böyük final | zalda | komanda kodu (və ya baş üzvün kodu) | susmaya görə bağlı (admin açır) |
| Fərdi superfinal | zalda | hər nəfərin şəxsi kodu | yoxdur |

**Cavab qaydası:** variant seçilir, sonra "Təsdiq et" basılır; təsdiqdən sonra dəyişmək olmur. 1/4 finalda adi üzv yalnız tövsiyə seçib göndərir, baş üzv onu görür və qərarı özü verir.

**Xal qaydası (ssenari):** düzgün cavab 100 xal, sürətə görə əlavə xal yoxdur; xallar yalnız cavab açıqlananda yenilənir; cavab verməyənə tam 60 san hesablanır; bərabərlikdə kumulyativ vaxtı az olan üstündür.

## Qeydlər
- Ehtiyat nüsxə/bərpa funksiyası çıxarılıb: məlumat Supabase-dədir. Gündən sonra **CSV Export** götürün.
- Pulsuz Supabase layihəsi uzun müddət istifadə olunmayanda (təxminən 1 həftə) pauza edilir. Tədbirdən əvvəl Dashboard-dan "Restore" edin.
- Aparıcı adları və günlər `stages` cədvəlindədir (`update stages set host='…' where seq=1;`).
- Sorğulama: hər cihaz saniyədə bir dəfə `get_state` çağırır (təxminən 20–40 cihaz üçün problem yoxdur).
