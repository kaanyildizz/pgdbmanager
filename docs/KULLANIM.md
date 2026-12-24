# pgdbmanager — kullanım

PostgreSQL için masaüstü araç. İnceleme ekranları veritabanını yalnız okur; veritabanına yalnız Veri aktarımı ekranı, sen onaylayınca yazar. Sürüm yükseltme ekranı PostgreSQL'in kendisini Linux sunucusunda yeni sürüme taşır.

`pgdbmanager.exe` dosyasına çift tıkla; yönetici izni istemez. Kendi penceresi açılır. Pencereyi kapatınca araç kapanır. Kurulum yok. Microsoft Edge WebView2 gerekir (Windows 11'de hazır gelir).

## Ekranlar

Bağlanırken parola dışındaki bilgiler bu bilgisayarda saklanır; giriş ekranının altındaki "Son bağlantılar"dan birine tıklayınca alanlar dolar, yalnız parolayı yazarsın.

Bağlanınca tablo kataloğu açılır. Soldaki koyu menüden ekran ve veritabanı seçilir; veritabanı adının yanındaki ↻ tablo listesini yeniden okur (başka bir araçla tablo eklediysen). **Hızlı bul** (Ctrl+K) tablo adını yazınca listeler: Enter kayıtlarını açar, Ctrl+Enter diyagramda, Shift+Enter katalogda gösterir. her ekranın başlığının altında ne işe yaradığı yazar. Uzun listelerde başlık satırı ve sayfa düğmeleri yerinde kalır, yalnız satırlar kayar. Diyagram ve Bağımlılık ekranlarında başlığın yanındaki açılır listeden tablo seçebilirsin. Açıklama için `?` üstünde bekle.

- **Diyagram**: kırmızı başlık tabloyu, mavi Materialized View'ı, yeşil View'ı gösterir. Uzak görünüm sadeleşir; yakınlaşınca ilişki ve kolon ayrıntıları açılır. Tabloya tıkla, sürükle, tekerlekle yaklaş. Tablo seçince doğrudan ilişkileri görünür. “View / Materialized View” bu nesneleri ve bağımlılıklarını gösterir. “Tüm kolonlar” kapalıyken View ve Materialized View yalnız ilişkili kolonları gösterir. “Metadata” menüsünden Netigma .config dosyası seçebilirsin. İki tablo ve kolonları katalogda eşleştiğinde kesikli çizgi oluşur. Bağımlılık ekranı bu bağlardaki eşleşmeleri ayrıca gösterir. Açıklama kutusu çizgi renklerini de gösterir: kırmızı birlikte silinir, turuncu bağı kopar, mor silmeyi engeller. `?` üstünde bekleyince çizgi uçlarının anlamı çıkar (çatal çok kayıt, tek çizgi 1:1, çift çizgi ana kayıt zorunlu, halka ana kayıt boş olabilir). Taşıdığın tablolar ve yüklediğin metadata bu bilgisayarda, aynı sunucu ve veritabanı için saklanır; uygulamayı yeniden açınca yerinde olur. ↺ varsayılan düzene döner. "Çıktı al" menüsünden SVG ya da PNG indir; indirilen dosyada ve baskıda açıklama da yer alır. Tek sayfada okunamayacak kadar büyük diyagram baskıda parçalara bölünür: ilk sayfa bütün diyagramı ve numaralı parça haritasını, sonraki sayfalar her parçayı okunur büyüklükte gösterir (en çok 60 parça; büyük kâğıt seçersen parça azalır).
- **İndeksler** ilişki kolonlarında B-tree/hash ve mekânsal kolonlarda GIST durumunu listeler. Aynı kolona bağlanan tablolar tek satırda toplanır; üstte kaç tanesinde indeks olmadığı yazar. Tablo, kolon, tür veya Var / Yok durumuyla filtreleyebilirsin. Metadata dosyası aynı bağlantıda diyagramla paylaşılır.
- **Pano**: veritabanının durumu grafiklerle. Sağlık ve yapı kalitesi göstergeleri İyi / Dikkat / Kötü der. Bir tablo çubuğuna tıklayınca katalog o tabloya göre filtrelenir. Boyutlar ve kayıt sayıları son VACUUM / ANALYZE'a göre tahminidir ("~" işareti), bu yüzden büyük veritabanında da hemen açılır. Bir dakika içinde yeniden açınca sonuç beklemeden gelir; "Yenile" taze okur.
- **Bağımlılık**: kayıt seç, "Silersem ne olur?" de. Başlıktaki kutu "Silinebilir" ya da "Silinemez" der; silinemiyorsa hangi tablonun engellediğini ve önce kaç kaydın elle silinmesi gerektiğini yazar. Her tablonun yanında ona ne olacağı yazar: birlikte silinir, bağı kopar, silmeyi engeller, önce elle silinmeli. Kayıtlar 100'erli sayfalarla gelir (Önceki / Sonraki); kolon adına tıklayınca o kolona göre sıralanır (artan, azalan, sırasız). Kayıtları daraltmak için kolon başlığındaki filtreyi aç; başlıktaki kutu görünen kayıtların hepsini seçer. Seçim sayfa ya da sıra değişince korunur, filtre değişince sıfırlanır; alttaki "Seçimi temizle" hepsini bırakır. FK sonuçlarını ve yüklenmiş metadatadaki doğrudan kayıt eşleşmelerini incele. **Bağlı dosyalar**: `ilgilitablo` ve `ilgilitablo_verikodu` kolonları olan tablolarda, `ilgilitablo` seçili tablonun adı olan (büyük/küçük harf fark etmez; `yapi` için `yapi_ruhsati` gelmez) ve `ilgilitablo_verikodu` seçili kaydın anahtarına eşit kayıtlar gösterilir. Tablonun tek kolonlu tamsayı anahtarı yoksa bu arama yapılmaz. **Bağlı olduğu kayıtlar**: seçili kaydın FK ile bağlı olduğu üst kayıtlar ve onların üstleri (ödeme → fatura → sipariş → müşteri gibi). Silme bunlara dokunmaz; kaydın nereye ait olduğunu gösterir. Geometri ve binary kolonlar önizlemede kısaltılır.
- **Tablo kataloğu** şema, tablo adı ve tahmini kayıt sayısını listeler. Hiç ANALYZE görmemiş tabloda sayı yerine "–" çıkar. Arama kutusu kolon adlarında da arar: adı uymayan ama kolonu uyan tablolar en sonda, altında uyan kolonlarla listelenir.

## Veri aktarımı

Menüde "Veri aktarımı". Dosyayı pencereye bırak ya da "Dosya seç" de. Dosya bu bilgisayarda okunur; satırlar yalnız bağlı olduğun veritabanına gider.

- **Dosya türleri**: CSV / TXT (ayırıcı virgül, noktalı virgül, sekme ya da dikey çizgi), Excel (.xlsx; sayfa seçilir), Shapefile (.shp + .dbf + .prj birlikte seçilir ya da hepsi tek .zip içinde), GeoJSON, KML / KMZ.
- **1 Dosya**: karakter kodu (UTF-8, Türkçe Windows-1254 …), ayırıcı ve başlık satırı kendiliğinden bulunur; Türkçe harfler bozuk görünüyorsa karakter kodunu değiştir, önizleme hemen yenilenir.
- **2 Hedef**: "Yeni tablo" şema ve ad ister, kendi sıralı anahtar kolonunu ekler. "Var olan tablo" seçilince kolonlar adına göre eşlenir.
- **3 Kolonlar**: her kolonun adı ve tipi önerilir (tam sayı, ondalık, tarih, evet/hayır, metin …); işareti kaldırılan kolon aktarılmaz. Baştaki sıfırı olan değerler (telefon, TC no, posta kodu) metin kalır. Ondalık işareti (1.234,56 ya da 1,234.56) ve tarih sırası (gün.ay.yıl …) dosyadan tahmin edilir, değiştirilebilir.
- **4 Geometri**: Shapefile, GeoJSON ve KML'de geometri dosyadan gelir. CSV / Excel'de X / Y (boylam / enlem) kolonları ya da WKT kolonu seçilir; X ve Y ters ise (kuzey değeri X kolonundaysa) kendiliğinden düzeltilir.
  - **Koordinat sistemi**: .prj dosyası varsa oradan tanınır. Yoksa ya da tanınmazsa Türkiye'de kullanılan sistemler (TUREF / ITRF96 TM27–TM45, ED50, UTM 35–38 …) ilk noktanın düşeceği yerle listelenir; doğru olanı seç ya da EPSG koduyla / adla ara. Sistem seçilmeden aktarım başlamaz: yanlış sistem veriyi yanlış yere koyar.
  - **Hedef sistem**: varsayılan EPSG:4326 (WGS84 enlem / boylam). "Dosyadaki gibi kalsın" ya da başka bir sistem de seçilebilir. Var olan tabloda kolonun kendi sistemi kullanılır.
  - **Boyut**: "2B: Z değerini at" varsayılandır; "Dosyadaki gibi" Z'yi korur, "3B: Z yoksa 0 yaz" eksik Z'yi 0 yapar.
  - "Tekil ya da Multi" (Polygon → MultiPolygon), "Geçersiz şekilleri onar", "X ve Y yer değiştir" ve "Mekânsal indeks (GiST) oluştur" seçenekleri aynı bölümdedir.
- **Kontrol et**: hiçbir şey yazmadan dener. Tipe uymayan hücreleri satır numarası ve değeriyle, boş bırakılamayan kolonları, yinelenen ya da tabloda zaten olan anahtarları, bulunmayan üst kayıtları (FK), geometri tipini ve verinin düşeceği alanı gösterir. Hata varken "Aktar" kapalıdır.
- **Sıra (sequence / identity)**: var olan tabloda anahtar sıradan geliyorsa o kolon eşlenmez, numaraları veritabanı verir. Sıra tablodaki en büyük değerin gerisinde kalmışsa (elle eklenmiş kayıtlar yüzünden) aktarım öncesi düzeltilir. Anahtar dosyadan geliyorsa aktarımdan sonra sıra en büyük değere çekilir; sonraki eklemeler çakışmaz. Sırası olmayan anahtarda "en büyük değerden devam et" seçilebilir.
- **Aynı anahtar varsa**: dur (varsayılan), o satırı atla ya da var olan kaydı güncelle. "Önce tabloyu boşalt" yalnız sen işaretlersen çalışır.
- **Aktar**: veritabanını, tabloyu ve satır sayısını söyleyen onay penceresinden sonra tek işlemde yazar. Bir satır bile yazılamazsa hiçbiri yazılmaz ve neden söylenir. Bittiğinde eklenen / güncellenen / atlanan satır sayısı ve "Kayıtlarını aç" bağlantısı çıkar.
- Geometri için veritabanında PostGIS kurulu olmalıdır; değilse yalnız öznitelikler aktarılır. Yeni tablo için şemada CREATE, var olan tablo için INSERT yetkisi gerekir; yoksa ekran bunu söyler.

## Sürüm yükseltme

Menüde "Sürüm yükseltme". Debian / Ubuntu üstündeki PostgreSQL'i PostGIS'iyle birlikte daha yeni bir ana sürüme taşır. Bağlantındaki kullanıcı superuser olmalıdır.

- **1 Sunucu**: PostgreSQL bağlantısı paket kurmaya yetmez, Linux sunucusuna da erişmek gerekir. SSH ile (yalnız anahtarla; parola sorulmaz) ya da bu bilgisayardaki Linux (WSL) seçilir. Sunucu ilk kez görülüyorsa ya da anahtarı değişmişse parmak izi gösterilir ve onayın istenir. Yönetici sunucuda bir kez yükseltme betiğini ve yalnız onu çalıştırmaya izin veren sudo satırını kurar; komutları ekran verir. Uygulamanın yeni sürümünde betik değiştiyse ekran yeniden kurulmasını ister. Bağlı olduğun veritabanı ile sunucudaki aynı değilse devam edilmez.
- **2 Ön kontrol**: hiçbir şey değiştirmez. "Engel" varsa yükseltme başlamaz; "Uyarı" bilmen gerekeni söyler.
- **3 Hedef sürüm**: listede yalnız şu ankinden yeni sürümler vardır. Liste her gün postgresql.org'dan ve sunucunun paket deposundan okunur; "Sürümleri şimdi kontrol et" hemen yeniler. Aynı ana sürümün içindeki küçük güncellemeler (14.24 → 14.25 gibi) bu ekrandan yapılmaz.
- **Güncellemeyi incele**: varolan durumu, yapılacak güncellemeyi, gereken disk alanını ve kurulacak paketleri yan yana gösterir. PostGIS paketi seçilen sürümle açılmıyorsa bunu söyler ve başlatmaz. "Onayla ve başlat" deyince süreç başlar.
- **Hazırlık (kesinti yok)**: tam yedek alınır, dosyaları doğrulanır, geçici bir kopyada açılarak denenir. Yeni sürüm boş bir porta (5444'ten başlayarak) kurulur. Prova açıksa bütün veri bir kez taşınıp karşılaştırılır; beklenen kesinti süresi de böyle ölçülür.
- **Kesintiyi başlat**: ayrıca onay ister. Veritabanı herkese kapanır, veri taşınır, sonra her şey iki tarafta karşılaştırılır: şema, yetkiler, parolalar, ayarlar, sequence'ler, large object'ler, her tablonun satır sayısı ve içerik özeti, mekânsal sorgular. Açıklanamayan tek bir fark bile geçişi durdurur ve eski sunucu geri açılır.
- **Geçişi onayla**: sunucu adını yazarak onaylarsın. Yeni sürüm eski portu alır. Önce yalnız bu uygulama bağlanıp her veritabanını dener; deneme geçerse sunucu herkese açılır, geçmezse eskiye dönülür. Geçişi giriş ekranından onayladıysan denemenin başlaması için giriş yap. Uygulamaların bağlantı ayarları değişmez.
- **Kendiliğinden geri dönüş**: iş yarıda kalırsa, sunucu yeniden başlarsa ya da 60 dakika içinde geçiş onaylanmazsa eski sunucu geri açılır. Geri dönüşün kendisi yarıda kesilirse de kendiliğinden sürer; sürmezse ekran bunu söyler ve "Geri dön" kaldığı yerden bitirir.
- **Geri dön**: geçişten sonra da kullanılabilir. Geçişten sonra yazılanlar eski sürümde yoktur; önce dökümü alınır, yeri ekranda yazar. Uygulama yoksa sunucudaki `GERI-DONUS.txt` aynı işi elle anlatır.
- Uygulamayı kapatabilirsin: iş sunucuda sürer. Yeniden açınca, veritabanı kapalıyken bile, durumu giriş ekranında görünür. WSL'de iş bitene kadar bilgisayarı kapatma: kapanırsa iş kesilir ve WSL yeniden açılınca eski sunucu geri gelir.
- Eski sürüm, yedek ve dökümler silinmez. Yerleri sonuç ekranında yazar; artık gerek kalmadığında sunucu yöneticisi siler.
- **Desteklenmeyenler** (ön kontrol durdurur): Docker / Kubernetes, Patroni gibi yüksek erişilebilirlik kurulumları, replikalar, abonelikler (subscription), tablespace, PostGIS 2, PostGIS topology verisi, bağlantıya kapatılmış veritabanı, PostgreSQL 12'den eski sürümler, Red Hat ailesi.

Tapu tabloları (adı `tk_` ile başlayan) ve Netcad Dashboards tabloları (dashboard, charts, nd_… gibi; bu adlardan en az 5'ini barındıran şemadakiler) baştan gizlidir. Sol menüde veritabanı bilgisinin altındaki "Tablolara dahil et" grubundaki "Tapu" ve "Netcad Dashboards" kutularıyla her biri ayrı açılır; yanında kaç tablo olduğu yazar. Bağımlılık hesabı gizliyken de bu tabloları dikkate alır; sonuçta gizli tablolarda eşleşme varsa "Göster" ilgili grubu açar.

Sağ üstteki "Çıktı al" yazdırır, PDF ya da Excel indirir (A4-A0). Excel'e ekranda görünen liste gider: katalog (aramaya uyan tablolar), indeksler (filtreye uyan satırlar), Pano'daki tablo istatistikleri, Bağımlılık sonucu (özet sayfası ve her tablo ayrı sayfa) ya da kayıt listesi. Kayıt listesinde yalnız ekrandaki sayfa değil, filtreye uyan bütün kayıtlar aynı sırayla ve hücreler kısaltılmadan yazılır (en çok 50.000 kayıt ya da 32 MB metin; fazlası varsa dosyadaki "Not" sayfası söyler).

## Güvenlik

- Elle SQL yazılacak yer yoktur. Ekrandan yalnız tablo, kolon ve değer gider. Değerler parametre olarak bağlanır.
- Ağ portu açılmaz. Parola, rapor ve PDF diske yazılmaz (indirdiğin dosya hariç). Son bağlantıların sunucu, port, veritabanı ve kullanıcı adı, diyagram yerleşimi ve metadata bağları (yalnız tablo ve kolon adları) bu bilgisayarda saklanır (`%LOCALAPPDATA%\pgdbmanager\ayar.json`).
- Bağlantılar hız için açık tutulur: boşta 5 dakika kalan kapanır; çıkışta ve yeniden bağlanırken hepsi kapanır.
- İnceleme ekranlarındaki her sorgu READ ONLY işlemde çalışır. search_path sabittir, başka kullanıcının koyduğu tuzak fonksiyon çalışmaz.
- Veritabanına yazan tek yer Veri aktarımıdır: yalnız seçtiğin tabloya, onayından sonra, tek işlemde. Dosyadaki değerler veri olarak gider, SQL olarak çalışmaz.
- Sürüm yükseltme sunucuda yalnız uygulamanın içindeki sabit betiği çalıştırır; ekrandan komut yazılamaz. SSH'de parola kullanılmaz ve saklanmaz, sunucunun anahtarı onayladığından farklıysa bağlanılmaz. Parolalar günlükte görünmez, veri bu bilgisayardan geçmez.
- Yalnız inceleme yapacaksan `postgres` yerine yalnız okuyan bir rol kullan (`pg_read_all_data`, `pg_monitor`); aktarım için hedef tabloya INSERT yetkisi olan bir rol yeter.

## Sınırlar

- Trigger'ın yaptığı iş hesaplanmaz, yalnız adı gösterilir.
- Etki taraması 200.000 bağda durur; çok sayıda bağlantı varsa sonuçların yalnız bir bölümü gösterilir. Üst kayıt taraması 8 basamakta ya da 20.000 kayıtta durur.
- RESTRICT her zaman engel sayılır. SET DEFAULT değerinin geçerli olup olmadığına bakılmaz.
- Sorgu süresi en çok 30 saniye, kilit beklemesi 2 saniye.
- Veri aktarımı: dosya belleğe okunur; yüz binlerce satır rahat aktarılır, çok büyük dosyalar (GB) için `COPY` / `shp2pgsql` daha uygundur. Eski .xls ve 4 GB üstü zip okunmaz. Aynı anda tek aktarım yürür.
