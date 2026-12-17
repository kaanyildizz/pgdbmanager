# pgdbmanager — kullanım

PostgreSQL için masaüstü araç. Veritabanını yalnız okur.

`pgdbmanager.exe` dosyasına çift tıkla; yönetici izni istemez. Kendi penceresi açılır. Pencereyi kapatınca araç kapanır. Kurulum yok. Microsoft Edge WebView2 gerekir (Windows 11'de hazır gelir).

## Ekranlar

Bağlanınca tablo kataloğu açılır. Soldaki koyu menüden ekran ve veritabanı seçilir; her ekranın başlığının altında ne işe yaradığı yazar. Uzun listelerde başlık satırı ve sayfa düğmeleri yerinde kalır, yalnız satırlar kayar. Diyagram ve Bağımlılık ekranlarında başlığın yanındaki açılır listeden tablo seçebilirsin. Açıklama için `?` üstünde bekle.

- **Diyagram**: kırmızı başlık tabloyu, mavi Materialized View'ı, yeşil View'ı gösterir. Uzak görünüm sadeleşir; yakınlaşınca ilişki ve kolon ayrıntıları açılır. Tabloya tıkla, sürükle, tekerlekle yaklaş. Tablo seçince doğrudan ilişkileri görünür. “View / Materialized View” bu nesneleri ve bağımlılıklarını gösterir. “Tüm kolonlar” kapalıyken View ve Materialized View yalnız ilişkili kolonları gösterir. “Metadata” menüsünden Netigma .config dosyası seçebilirsin. İki tablo ve kolonları katalogda eşleştiğinde kesikli çizgi oluşur. Bağımlılık ekranı bu bağlardaki eşleşmeleri ayrıca gösterir. Açıklama kutusu çizgi renklerini de gösterir: kırmızı birlikte silinir, turuncu bağı kopar, mor silmeyi engeller. `?` üstünde bekleyince çizgi uçlarının anlamı çıkar (çatal çok kayıt, tek çizgi 1:1, çift çizgi ana kayıt zorunlu, halka ana kayıt boş olabilir). Taşıdığın tablolar ve yüklediğin metadata bu bilgisayarda, aynı sunucu ve veritabanı için saklanır; uygulamayı yeniden açınca yerinde olur. ↺ varsayılan düzene döner. "Çıktı al" menüsünden SVG ya da PNG indir; indirilen dosyada ve baskıda açıklama da yer alır. Tek sayfada okunamayacak kadar büyük diyagram baskıda parçalara bölünür: ilk sayfa bütün diyagramı ve numaralı parça haritasını, sonraki sayfalar her parçayı okunur büyüklükte gösterir (en çok 60 parça; büyük kâğıt seçersen parça azalır).
- **İndeksler** ilişki kolonlarında B-tree/hash ve mekânsal kolonlarda GIST durumunu listeler. Aynı kolona bağlanan tablolar tek satırda toplanır; üstte kaç tanesinde indeks olmadığı yazar. Tablo, kolon, tür veya Var / Yok durumuyla filtreleyebilirsin. Metadata dosyası aynı bağlantıda diyagramla paylaşılır.
- **Pano**: veritabanının durumu grafiklerle. Sağlık ve yapı kalitesi göstergeleri İyi / Dikkat / Kötü der. Bir tablo çubuğuna tıklayınca katalog o tabloya göre filtrelenir. Boyutlar ve kayıt sayıları son VACUUM / ANALYZE'a göre tahminidir ("~" işareti), bu yüzden büyük veritabanında da hemen açılır. Bir dakika içinde yeniden açınca sonuç beklemeden gelir; "Yenile" taze okur.
- **Bağımlılık**: kayıt seç, "Silersem ne olur?" de. Başlıktaki kutu "Silinebilir" ya da "Silinemez" der; silinemiyorsa hangi tablonun engellediğini ve önce kaç kaydın elle silinmesi gerektiğini yazar. Her tablonun yanında ona ne olacağı yazar: birlikte silinir, bağı kopar, silmeyi engeller, önce elle silinmeli. Kayıtlar 100'erli sayfalarla gelir (Önceki / Sonraki); kolon adına tıklayınca o kolona göre sıralanır (artan, azalan, sırasız). Kayıtları daraltmak için kolon başlığındaki filtreyi aç; başlıktaki kutu görünen kayıtların hepsini seçer. Seçim sayfa ya da sıra değişince korunur, filtre değişince sıfırlanır; alttaki "Seçimi temizle" hepsini bırakır. FK sonuçlarını ve yüklenmiş metadatadaki doğrudan kayıt eşleşmelerini incele. **Bağlı dosyalar**: `ilgilitablo` ve `ilgilitablo_verikodu` kolonları olan tablolarda, `ilgilitablo` seçili tablonun adı olan (büyük/küçük harf fark etmez; `yapi` için `yapi_ruhsati` gelmez) ve `ilgilitablo_verikodu` seçili kaydın anahtarına eşit kayıtlar gösterilir. Tablonun tek kolonlu tamsayı anahtarı yoksa bu arama yapılmaz. **Bağlı olduğu kayıtlar**: seçili kaydın FK ile bağlı olduğu üst kayıtlar ve onların üstleri (ödeme → fatura → sipariş → müşteri gibi). Silme bunlara dokunmaz; kaydın nereye ait olduğunu gösterir. Geometri ve binary kolonlar önizlemede kısaltılır.
- **Tablo kataloğu** şema, tablo adı ve tahmini kayıt sayısını listeler. Hiç ANALYZE görmemiş tabloda sayı yerine "–" çıkar. Arama kutusu kolon adlarında da arar: adı uymayan ama kolonu uyan tablolar en sonda, altında uyan kolonlarla listelenir.

Tapu tabloları (adı `tk_` ile başlayan) ve Netcad Dashboards tabloları (dashboard, charts, nd_… gibi; bu adlardan en az 5'ini barındıran şemadakiler) baştan gizlidir. Sol menüde veritabanı bilgisinin altındaki "Tablolara dahil et" grubundaki "Tapu" ve "Netcad Dashboards" kutularıyla her biri ayrı açılır; yanında kaç tablo olduğu yazar. Bağımlılık hesabı gizliyken de bu tabloları dikkate alır; sonuçta gizli tablolarda eşleşme varsa "Göster" ilgili grubu açar.

Sağ üstteki "Çıktı al" yazdırır, PDF ya da Excel indirir (A4-A0). Excel'e ekranda görünen liste gider: katalog (aramaya uyan tablolar), indeksler (filtreye uyan satırlar), Pano'daki tablo istatistikleri, Bağımlılık sonucu (özet sayfası ve her tablo ayrı sayfa) ya da kayıt listesi.

## Güvenlik

- Elle SQL yazılacak yer yoktur. Ekrandan yalnız tablo, kolon ve değer gider. Değerler parametre olarak bağlanır.
- Ağ portu açılmaz. Parola, rapor ve PDF diske yazılmaz (indirdiğin dosya hariç). Diyagram yerleşimi ve metadata bağları (yalnız tablo ve kolon adları) bu bilgisayarda saklanır.
- Bağlantılar hız için açık tutulur: boşta 5 dakika kalan kapanır; çıkışta ve yeniden bağlanırken hepsi kapanır.
- Her sorgu READ ONLY işlemde çalışır. search_path sabittir, başka kullanıcının koyduğu tuzak fonksiyon çalışmaz.
- En iyisi: bağlanırken `postgres` yerine yalnız okuyan bir rol kullan (`pg_read_all_data`, `pg_monitor`).

## Sınırlar

- Trigger'ın yaptığı iş hesaplanmaz, yalnız adı gösterilir.
- Etki taraması 200.000 bağda durur; çok sayıda bağlantı varsa sonuçların yalnız bir bölümü gösterilir. Üst kayıt taraması 8 basamakta ya da 20.000 kayıtta durur.
- RESTRICT her zaman engel sayılır. SET DEFAULT değerinin geçerli olup olmadığına bakılmaz.
- Sorgu süresi en çok 30 saniye, kilit beklemesi 2 saniye.
