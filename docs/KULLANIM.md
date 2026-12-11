# pgdbmanager — kullanım

PostgreSQL için masaüstü araç. Veritabanını yalnız okur.

`pgdbmanager.exe` dosyasına çift tıkla, yönetici iznine Evet de. Kendi penceresi açılır. Pencereyi kapatınca araç kapanır. Kurulum yok. Microsoft Edge WebView2 gerekir (Windows 11'de hazır gelir).

## Ekranlar

Bağlanınca tablo kataloğu açılır. Diyagram ve Bağımlılık ekranlarında başlığın yanındaki açılır listeden tablo seçebilirsin. Açıklama için `?` üstünde bekle.

- **Diyagram**: kırmızı başlık tabloyu, mavi Materialized View'ı, yeşil View'ı gösterir. Uzak görünüm sadeleşir; yakınlaşınca ilişki ve kolon ayrıntıları açılır. Tabloya tıkla, sürükle, tekerlekle yaklaş. Tablo seçince doğrudan ilişkileri görünür. “View / Materialized View” bu nesneleri ve bağımlılıklarını gösterir. “Tüm kolonlar” kapalıyken View ve Materialized View yalnız ilişkili kolonları gösterir. “Metadata” menüsünden Netigma .config dosyası seçebilirsin. İki tablo ve kolonları katalogda eşleştiğinde kesikli çizgi oluşur. Bağımlılık ekranı bu bağlardaki eşleşmeleri ayrıca gösterir. Taşıdığın tablolar uygulama açık kaldıkça yerinde kalır, ↺ varsayılan düzene döner. "Çıktı al" menüsünden SVG ya da PNG indir.
- **İndeksler** ilişki kolonlarında B-tree/hash ve mekânsal kolonlarda GIST durumunu listeler. Tablo, kolon, tür veya Var / Yok durumuyla filtreleyebilirsin. Metadata dosyası aynı bağlantıda diyagramla paylaşılır.
- **Pano**: veritabanının durumu grafiklerle. Sağlık ve yapı kalitesi göstergeleri İyi / Dikkat / Kötü der. Bir tablo çubuğuna tıklayınca katalog o tabloya göre filtrelenir.
- **Bağımlılık**: kayıt seç, "Silersem ne olur?" de. Kayıtları daraltmak için kolon başlığındaki filtreyi aç. FK sonuçlarını ve yüklenmiş metadatadaki doğrudan kayıt eşleşmelerini incele. Geometri ve binary kolonlar önizlemede kısaltılır.
- **Tablo kataloğu** şema, tablo adı ve tahmini kayıt sayısını listeler.

Adı `tk_` ile başlayan (tapu) tablolar baştan gizlidir. Sol alttaki "Tapu tablolarını da dahil et" kutusu açar. Bağımlılık hesabı gizliyken de bu tabloları dikkate alır.

Sağ üstteki "Çıktı al" yazdırır ya da PDF indirir (A4-A0).

## Güvenlik

- Elle SQL yazılacak yer yoktur. Ekrandan yalnız tablo, kolon ve değer gider. Değerler parametre olarak bağlanır.
- Ağ portu açılmaz. Parola, rapor ve PDF diske yazılmaz (indirdiğin dosya hariç).
- Her sorgu READ ONLY işlemde çalışır. search_path sabittir, başka kullanıcının koyduğu tuzak fonksiyon çalışmaz.
- En iyisi: bağlanırken `postgres` yerine yalnız okuyan bir rol kullan (`pg_read_all_data`, `pg_monitor`).

## Sınırlar

- Trigger'ın yaptığı iş hesaplanmaz, yalnız adı gösterilir.
- Etki taraması 200.000 bağda durur; çok sayıda bağlantı varsa sonuçların yalnız bir bölümü gösterilir.
- RESTRICT her zaman engel sayılır. SET DEFAULT değerinin geçerli olup olmadığına bakılmaz.
- Sorgu süresi en çok 30 saniye, kilit beklemesi 2 saniye.
