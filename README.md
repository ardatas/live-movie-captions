# Canlı Altyazı

Bilgisayarda ve tablette film izlerken canlı altyazı için bir başlangıç. Bu sürüm yerel video oynatıcıyı, mikrofonsuz örnek altyazıyı ve tarayıcı destekliyorsa mikrofonla konuşmanın aynı dilde yazıya çevrilmesini içerir. Çeviri ve doğrudan film sesi henüz yok.

## Çalıştır

```sh
python3 -m http.server 8765 --bind 127.0.0.1
# http://127.0.0.1:8765
node --test captions.test.mjs
```

Yerel video video seçicide açılır, uygulama dosyayı sunucuya yüklemez. Mikrofon modu yalnızca açık onaydan sonra açılır; tarayıcı sağlayıcısı sesi uzakta işleyebilir. Tablet için mikrofon denemesi güvenilir HTTPS ve destekleyen tarayıcı gerektirebilir.

## Sonraki adım

1. Önce kendi kısa test klibimizle Mac ve iPad/Android uyumluluğu, altyazı gecikmesi ve okunabilirlik ölçülsün.
2. Yerel oynatıcıdan izinli video sesini doğrudan alan bir adaptör ve cihazda çalışan bir konuşma tanıma modeli değerlendirelim. Mikrofon sadece ilk kavram kanıtı.
3. Türkçe çeviri isteniyorsa, İngilizce/Almanca konuşma tanımanın üstüne ayrı bir çeviri katmanı ve gecikme testi ekleyelim.
4. Prime Video ve RTL+ tarafında önce oynatıcının sağladığı altyazı seçeneklerini kontrol edelim. Bu prototip korumalı akışı yakalamaz veya DRM'yi aşmaz. Gerekirse bilgisayardan tablete yalnızca altyazı metnini gönderen ikinci ekran modunu değerlendirelim.

[Tarayıcı konuşma tanıma ve gizlilik notları (MDN)](https://developer.mozilla.org/en-US/docs/Web/API/SpeechRecognition).
