# pgdbmanager — kullanım

PostgreSQL için masaüstü araç. Veritabanını yalnız okur.

`pgdbmanager.exe` dosyasına çift tıkla, yönetici iznine Evet de. Kendi penceresi açılır. Pencereyi kapatınca araç kapanır. Kurulum yok. Microsoft Edge WebView2 gerekir (Windows 11'de hazır gelir).

## Ekranlar

Solda menü, yanında tablo listesi var. Tabloyu bir kez seç, üç tablo ekranı da onu gösterir. Açıklama için `?` üstünde bekle.

- **Diyagram**: çizgi rengi, ana kayıt silinince ne olacağını gösterir. Çizgi uçları ilişkinin türünü gösterir: çatal çok kayıt, tek çizgi 1:1, çift çizgi ana kayıt zorunlu, halka ana kayıt boş olabilir. Tabloya tıkla, sürükle, tekerlekle yaklaş. Soldaki kutudan şema seç. "Görünümler" view'ları ekler. Taşıdığın tablolar uygulama açık kaldıkça yerinde kalır, ↺ yerine koyar. "Çıktı al" menüsünden SVG ya da PNG indir.
- **Pano**: veritabanının durumu grafiklerle. Sağlık ve yapı kalitesi göstergeleri İyi / Dikkat / Kötü der. Çubuğa tıkla, tablonun sözlüğü açılır.
- **Silme etkisi**: kayıt seç, "Silersem ne olur?" de. Silme ve geri alma SQL'i indir.
- **Sözlük**: tablonun kolonları. "Tüm tablolar" seçiliyken PDF tam sözlüğü verir.
- **Riskli tablolar**: silme zinciri en uzun tablolar üstte.
- **Arama**: bir değeri tüm tablolarda arar.
- **Karşılaştır**: iki veritabanının yapısı ya da bugünkü yapı ile kayıtlı dosya.
- **Canlı durum**: oturumlar, kilitler, açık unutulan işlemler, replikasyon.
- **Denetim**: yapı, performans, bakım, güvenlik ve KVKK, harita (PostGIS), ayar önerisi.

Adı `tk_` ile başlayan (tapu) tablolar baştan gizlidir. Sol alttaki "Tapu tablolarını da dahil et" kutusu açar. Silme kararı ve sayılar gizliyken de onları hesaba katar.

Sağ üstteki "Çıktı al" yazdırır ya da PDF indirir (A4-A0).

## Güvenlik

- Elle SQL yazılacak yer yoktur. Ekrandan yalnız tablo, kolon ve değer gider. Değerler parametre olarak bağlanır.
- Ağ portu açılmaz. Parola, rapor ve PDF diske yazılmaz (indirdiğin dosya hariç).
- Her sorgu READ ONLY işlemde çalışır. search_path sabittir, başka kullanıcının koyduğu tuzak fonksiyon çalışmaz.
- En iyisi: bağlanırken `postgres` yerine yalnız okuyan bir rol kullan (`pg_read_all_data`, `pg_monitor`).

## Sınırlar

- Tetikleyicinin yaptığı iş hesaplanmaz, yalnız uyarı çıkar.
- Etki taraması 200.000 bağda durur, sonuç "en az" diye yazılır. Betik sınırı 50.000.
- RESTRICT her zaman engel sayılır. SET DEFAULT değerinin geçerli olup olmadığına bakılmaz.
- Geri alma betiği, üretildiği andaki kayıtları tutar. Silmeden hemen önce üret.
- Sorgu süresi en çok 30 saniye, kilit beklemesi 2 saniye.
