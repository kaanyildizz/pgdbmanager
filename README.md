# pgdbmanager

PostgreSQL için Windows masaüstü aracı. İnceleme ekranları veritabanını **yalnız okur**; veritabanına yalnız **Veri aktarımı** ekranı, sen onaylayınca yazar. **Sürüm yükseltme** ekranı PostgreSQL'i Linux sunucusunda yeni sürüme taşır; her kritik adımı ayrı onayla yapar. Uygulama `postgres` ile çalışmaz: `dbmanager_user` yalnız okur, `dbmanager_aktarim` yalnız tek tek yetki verilen tablolara yazar.

pgAdmin ve DBeaver'da olmayan ya da zahmetli olan işlere odaklanır:

- **Diyagram**: şemadaki tablo, View ve Materialized View ilişkilerini gösterir. Çizgi rengi, ana kayıt silinince ne olacağını gösterir; açıklama kutusu bunu anlatır. Uzak görünümde çizim sadeleşir; yakınlaşınca kolon ayrıntıları açılır. Metadata dosyasındaki ilişkiler de eklenebilir; metadata ve taşınan yerleşim veritabanı başına saklanır. SVG ve PNG olarak indirilebilir; tek sayfaya sığmayan diyagram baskıda numaralı parçalara bölünür.
- **Pano**: veritabanının durumu grafiklerle: sağlık göstergeleri, yapı kalitesi (açıklama, anahtar, FK indeksi payı), en büyük tablolar, okuma şekli, ölü kayıt, yazma yoğunluğu. Sayılar istatistik görünümlerinden ve katalogdan gelir, kayıt ve dosya boyutu okunmaz; binlerce tabloda da hemen açılır.
- **Bağımlılık**: kayıt seç, silinirse hangi kayıtların etkileneceğini gör. Silmenin engellenip engellenmediği ve her tabloya ne olacağı yazar. FK etkileri, metadata eşleşmeleri ve bağlı dosyalar (`ilgilitablo` / `ilgilitablo_verikodu`) ayrı gösterilir. Kaydın bağlı olduğu üst kayıtlar da zincir boyunca listelenir. Kayıt listesi sayfalanır ve kolona göre sıralanır.
- **Tablo kataloğu**: tablo ya da kolon adıyla arar.
- **Veri aktarımı**: CSV / TXT, Excel (.xlsx), Shapefile (ayrı dosyalar ya da .zip), GeoJSON ve KML / KMZ dosyasını yeni ya da var olan tabloya alır. Karakter kodu, ayırıcı, ondalık işareti, tarih sırası ve kolon tipleri dosyadan tahmin edilir. Koordinat sistemi `.prj` dosyasından tanınır, yoksa adaylar verinin düşeceği yerle listelenir; veri istenirse EPSG:4326'ya çevrilir, Z atılır. Var olan tabloda sıra (sequence / identity) geride kalmışsa düzeltilir, aktarımdan sonra en büyük anahtara çekilir. Önce "Kontrol et" hiçbir şey yazmadan dener; "Aktar" tek işlemde yazar, hata olursa hiçbir satır kalmaz.
- **Sürüm yükseltme**: Debian / Ubuntu üstündeki PostgreSQL'i PostGIS'iyle birlikte daha yeni bir ana sürüme taşır. Sürüm listesi her gün postgresql.org'dan ve sunucunun paket deposundan (apt.postgresql.org) okunur; yalnız şu ankinden yeni ve gerçekten kurulabilen sürümler çıkar. Tam yedek alınıp açılarak denenir, yeni sürüm boş bir porta kurulur, veri taşınır, şema, yetkiler ve her satır iki tarafta karşılaştırılır. Tek bir açıklanamayan fark varsa geçiş yapılmaz. Geçişten sonra adres, port, veritabanları, kullanıcılar ve parolalar aynıdır; eski sürüm silinmez, "Geri dön" ile geri gelir. Eklentiler sonunda kurulu paketin sürümüne çıkarılır; çalışamayan eski PostGIS fonksiyonları istenirse yeni sunucuya bırakılmaz. İşin sonunda **sürüm yükseltme raporu** PDF olarak alınır: nesne sayıları, her tablonun satırı, sequence'lerin kaldığı yer, eklentiler ve view sonuçları önce / sonra yan yana.
- **Hızlı bul** (Ctrl+K): tablo adını yaz, o tabloyla yapılabilecek her şey listelensin (diyagram, kayıtlar, katalog, indeksler, veri aktarımı) ve doğrudan oraya git. View, kolon, ekran ve işlem adları da bulunur; Türkçe harf farkı gözetilmez.
- Liste ve grafik ekranları **yazdırılır**, **PDF** ya da **Excel** olarak iner (A4–A0); diyagram PDF, SVG ve PNG, sürüm yükseltme raporu PDF olur.
- Tapu (`tk_` ile başlayan) ve Netcad Dashboards tabloları baştan gizlidir; Tablo kataloğunun üstündeki kutularla ayrı ayrı açılır. Netcad Dashboards listesi `src/app.js` içindeki `NDN`'dedir; bir tablo yalnız bu adlardan en az 5'ini barındıran şemadaysa gruba girer.

Ekranların kullanıcı anlatımı: [docs/KULLANIM.md](docs/KULLANIM.md). Exe ile birlikte `OKU.txt` adıyla dağıtılır.

## İndirme

Hazır paket bu deponun **[`dist`](dist)** klasöründedir: **[dist/pgdbmanager-1.0.0.zip](dist/pgdbmanager-1.0.0.zip)**

1. Bağlantıyı açın, sağ üstteki indirme düğmesine (**Download raw file**) basın.
2. Zip'i bir klasöre açın, `pgdbmanager.exe`'yi çalıştırın. Kurulum ve yönetici izni gerekmez.

Paketin içinde `pgdbmanager.exe` ve kullanım kılavuzu (`OKU.txt`) vardır. `dist` klasöründeki paket her zaman en güncel sürümdür.

## Gerekenler

| Ne | Neden |
|---|---|
| Windows 10/11, x64 | Pencere WebView2 ile açılır (Windows 11'de hazır) |
| Rust stable, MSVC araç zinciri | Derleme (`rustup default stable-x86_64-pc-windows-msvc`) |
| Visual Studio Build Tools (C++) | MSVC bağlayıcısı |
| Node.js 18+ | Yalnız testler |
| PostgreSQL 17 + PostGIS | Yalnız testler (geçici küme kurulur) |

## Derle, çalıştır

```powershell
cargo run                    # geliştirme sürümü
cargo build --release        # dağıtım exe'si: target\release\pgdbmanager.exe
```

İki sürüm de yönetici izni istemez; uygulama sistemde bir şey değiştirmez. Son bağlantı bilgisi (parola hariç) ve diyagram yerleşimi `%LOCALAPPDATA%\pgdbmanager\ayar.bin` dosyasında, Windows hesabına bağlı şifreyle (DPAPI) durur.

Dağıtım exe'si şu komutla derlenir; yoksa derleyenin Windows kullanıcı adı exe'nin içinde kalır:

```powershell
cargo build --release --locked --config "target.x86_64-pc-windows-msvc.rustflags=['--remap-path-prefix=$env:USERPROFILE=~']"
```

Dağıtım paketi: `target\release\pgdbmanager.exe` + `docs\KULLANIM.md` (adı `OKU.txt`). Yeni sürümde bu iki dosya `pgdbmanager-1.0.0` klasöründe zip'lenir ve `dist\` klasöründeki paketin yerine konur.

## Test

```powershell
powershell -ExecutionPolicy Bypass -File tests\run.ps1           # güvenlik + aktarım + silme testleri
powershell -ExecutionPolicy Bypass -File tests\run.ps1 -Ekran    # ek olarak her ekranın görüntüsü (tests\.calisma-ekran)
```

`run.ps1` dört test dosyasını yan yana koşar (yalnız biri için `-Tek imp`). Her biri kendi geçici PostgreSQL kümesini kurar (55432'den başlayan portlar), `tests\*.sql` ile doldurur, uygulamanın geliştirme sürümünü açar ve sayfayı DevTools (9340'tan başlayan portlar) üstünden sürer. İş bitince kümeyi siler. Gerçek bir veritabanına bağlanmaz. PostgreSQL başka yerdeyse: `-PgBin "D:\pg\bin"`.

| Dosya | Ne yapar |
|---|---|
| `tests/demo.sql`, `tk.sql`, `nd.sql`, `big.sql` | Örnek şema: zincirleme silme, tapu ve Netcad Dashboards tabloları, 250 tablo |
| `tests/evil.sql` | Tuzaklar: zehirli tablo/kolon adları, kötü cast, operatör, fonksiyon |
| `tests/yetki.mjs` | Kullanıcılar ve parolalar: yönetici girişinin reddi, ilk kurulum, tablo tablo yazma yetkisi, parolayı açık isteyen sahte sunucu, günlükte ve diskte parola araması |
| `tests/hazir.mjs` | Testlerin, sayfanın betikleri çalışana kadar beklemesi |
| `tests/pencere.mjs` | Testlerin parola penceresini bir insan gibi doldurması |
| `tests/sec.mjs` | SQL injection, XSS, CSP, ağ kilidi; hızlı bul; sayfalama, sıralama, üst kayıtlar, önbellek, Excel; gerçek silme ile tahmini karşılaştırır, geri alma betiğini dener |
| `tests/sec2.mjs` | Salt okur rol, kilitli tablo, yazdırma, filtre, büyük diyagram baskısı, sürüm yükseltme raporu |
| `tests/imp.mjs`, `tests/fx/` | Veri aktarımı: her dosya türü ekrandan aktarılır, tablo psql ile geri okunur. Koordinat dönüşümü, Z, delikli alan, sıra düzeltme, çakışma, salt okur rol, zehirli adlar |
| `tests/yukselt.sh`, `yukselt.sql` | Sürüm yükseltme betiği. `run.ps1` bunu koşmaz: systemd'li, tek kullanımlık bir Debian / Ubuntu ister. Kendi küçük kümelerini kurar, senaryoları yan yana şeritlerde koşar. `hepsi`: hedefte yapılan her tür değişiklik yakalanır; her adımda hata, her aşamada elektrik kesintisi, öldürülen iş, dolan disk, araya giren sistem güncellemesi, veritabanına tuzak kuran kullanıcı, eskimiş eklenti ve eski PostGIS'ten kalan fonksiyonlar denenir ve sonunda sunucu iş öncesiyle karşılaştırılır. `matris`: her kaynak sürümden her üst sürüme gidiş ve dönüş |
| `tests/shot.mjs` | Ekran görüntüleri ve örnek PDF'ler |

Her PR'dan önce `tests\run.ps1` geçmeli. GitHub Actions her push'ta biçim, clippy ve derlemeye bakar (arayüz testi orada koşmaz).

## Yapı

```
src/main.rs       HTTP uçları (axum), bağlantı, oturum, sayfa + CSP
src/baglan.rs     Bağlantı kapısı: parolayı açık isteyen sunucuya vermez, TLS sertifikasını tanır
src/gizli.rs      Parolalar bellekte şifreli, ayar dosyaları DPAPI ile
src/yetki.rs      İki kısıtlı kullanıcı: ilk kurulum, tablo tablo yazma yetkisi
src/sor.rs        Yönetici ve Linux parolasının yazıldığı küçük pencere; sayfa bu parolaları görmez
src/window.rs     Pencere (tao + wry/WebView2), PDF basımı
src/impact.rs     Bağımlılık sorgusu: FK zinciri ve eşleşen kayıtlar
src/tools.rs      Raporlar, yetim kayıt, geometri denetimi, yapı listesi
src/imp.rs        Veri aktarımı: geçici tablo, kontrol, tek işlemde yazma, koordinat sistemi arama
src/yuk.rs        Sürüm yükseltme: sunucuya bağlanma (yalnız ssh.exe; anahtar ya da parola, parola yalnız bellekte), izinli komut listesi, dışarıdan deneme
src/*.sql         Katalog sorguları; reports.sql başlığı: -- @grup|başlık|not[|i]
src/index.html    Pencere düzeni ve stiller
src/app.js        Ekranlar, metadata okuma, diyagram ve kullanıcı işlemleri
src/import.js     Dosya okuyucular: CSV, XLSX, Shapefile, GeoJSON, KML, zip; tip ve koordinat tahmini
src/aktar.js      Veri aktarımı ekranı
src/yetki.js      İlk kurulum ve yetki pencereleri
src/yukselt.js    Sürüm yükseltme ekranı
server/pgdbm-yukselt.sh  Yükseltmenin kendisi: sunucuda çalışan tek betik, exe'nin içine gömülür
build.rs          Manifest (yönetici izni istemez) ve ikon
```

Sayfa ve API ağ portu açmadan, uygulama içi `app.localhost` protokolüyle çalışır.

Hız: bağlantılar oturum boyunca havuzda tutulur (veritabanı başına en çok 8, boşta 5 dakika; aynı anda en çok 8 sorgu). Tablo ve FK listeleri her istekte yeniden okunmaz; katalog parmak izi (`stamp.sql`: satır sayısı ve xmin toplamı) değişmedikçe bellekteki liste kullanılır, böylece yeni bir FK hiçbir zaman kaçmaz. 3000 tabloda kayıt listesi ve bağımlılık hesabı ilk istekten sonra 30-60 ms sürer.

## Değişmez kurallar

Bu kurallar güvenlik için. Bozan değişiklik birleşmez.

1. **İnceleme salt okur.** Veri aktarımı dışındaki her sorgu `READ ONLY` işlemde, sabit `search_path` ile ve yazamayan bir kullanıcıyla çalışır. Yazan tek yer `src/imp.rs`'tir: `dbmanager_aktarim` ile, ayrı bir bağlantıda, yalnız kullanıcının seçtiği tabloya, onay penceresinden sonra ve tek işlemde yazar. `src/yuk.rs` veritabanına kalıcı bir şey yazmaz (geçişte yalnız okuyarak dener; yazma denemesini sunucudaki betik geçici tabloda yapar ve geri alır); sunucudaki işi `server/pgdbm-yukselt.sh` yapar ve yalnız oradaki sabit komutlar çağrılabilir. Başka bir uca yazma eklenmez.
2. **Elle SQL girişi yok.** Ekrandan yalnız tablo OID'si, kolon adı ve değer gelir. Değerler parametre olarak bağlanır, adlar `quote_ident` ile yazılır. Aktarımda dosya satırları `COPY` ile veri olarak gider; tip adı sabit listeden seçilir.
3. **CSP.** `main.rs`, `app.js`, `import.js`, `yetki.js`, `aktar.js` ve `yukselt.js` içeriğini sayfaya tek bir nonce ile ekler. Satır içi olay (`onclick="…"`) yazılmaz, resim yalnız `data:` olur, dışarıya istek çıkmaz.
4. **Port yok.** Uygulama dinleyen soket açmaz.
5. **Yükseltme eskiyi bozmaz.** Eski kümenin veri dizini silinmez, taşınmaz, üzerine yazılmaz; `pg_upgrade --link` / `--swap` kullanılmaz. Yedek açılıp denenmeden kurulum başlamaz. Açıklanamayan tek fark geçişi durdurur ve bunu geçmenin yolu yoktur. Eklenti güncellemesi geri alınamadığı için en sonda, eklenti dışında tek fark bırakmayacak biçimde yapılır. Yönetici olmayan birinin yazdığı fonksiyon hiçbir adımda yönetici yetkisiyle çalıştırılmaz (`GUVENLI`). Hata nerede olursa olsun sunucu kendiliğinden işlem öncesindeki hâline döner; yeni bir adım ekleyen, `tests/yukselt.sh` içindeki adım listesine de ekler. Parola günlüğe ve komut satırına yazılmaz.
6. Tapu ve Netcad Dashboards tabloları ekranda gizli olsa da bağımlılık hesabına girer.
7. **`postgres` günlük kullanıma girmez.** Yönetici girişi yalnız `src/yetki.rs`'te, ilk kurulum ve tablo yetkisi için alınır; kendi bağlantısında sabit komutlar çalışır, bağlantı kapanır. Kısıtlı kullanıcılara hazır geniş rol (`pg_read_all_data` gibi) verilmez; parola özetlerini okuyabilen giriş reddedilir. Yönetici ve Linux parolası yalnız `src/sor.rs` penceresinde yazılır, sayfadan geçmez (WebView2 kopyasını tutar). Parola `Gizli` tipinde taşınır; dosyaya, günlüğe, hata metnine ve komut satırına girmez. Yeni bir uç yönetici yetkisi istemez.
8. **Metadata kurumundur.** Hiçbir yere gönderilmez, diskte şifreli durur; gerçek kurum dosyası, tablo ya da kolon adı teste ve depoya konmaz.

## Birlikte çalışma

```powershell
git switch main; git pull --rebase           # güncel kal
git switch -c ozellik/kisa-ad                # her iş kendi dalında
# ... değiştir, tests\run.ps1 koş ...
git add -A; git commit -m "Ne değişti"
git push -u origin ozellik/kisa-ad           # GitHub'da PR aç, öbür kişi bakar
```

- `main` dalına doğrudan push yerine PR açın. PR birleşince dalı silin.
- Çakışmada: `git pull --rebase origin main`, çakışan dosyayı düzelt, `git add`, `git rebase --continue`.
- `cargo fmt` çalıştırmadan commit atmayın (CI bakar).
- `target/` ve test çıktıları depoya girmez (`.gitignore`); `dist/` klasörüne yalnız paketin zip'i konur.
