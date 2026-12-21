import { currentCaption, demoCues } from './captions.mjs';
const $ = id => document.getElementById(id);
const Recognition = window.SpeechRecognition || window.webkitSpeechRecognition;
let recognition, demoTimer, mediaUrl;
const status = text => { $('status').textContent = text; };
const caption = text => { $('caption').textContent = text; };
function reset() {
  clearTimeout(demoTimer);
  const old = recognition;
  recognition = undefined;
  if (old) old.abort();
  caption('');
  $('stop').disabled = true;
  $('start').disabled = !Recognition;
}
$('file').addEventListener('change', () => {
  const file = $('file').files[0];
  if (!file) return;
  if (mediaUrl) URL.revokeObjectURL(mediaUrl);
  mediaUrl = URL.createObjectURL(file);
  $('video').src = mediaUrl;
  $('video').hidden = false;
  $('empty').hidden = true;
  status('Video bu cihazdan açıldı.');
});
$('video').addEventListener('error', () => status('Tarayıcı bu videoyu oynatamadı. MP4 gibi desteklenen bir dosya dene.'));
$('demo').addEventListener('click', () => {
  reset();
  $('stop').disabled = false;
  status('Örnek altyazı gösteriliyor. Mikrofon kapalı.');
  function show(i) {
    if (i === demoCues.length) { reset(); status('Örnek bitti.'); return; }
    caption(demoCues[i]);
    demoTimer = setTimeout(() => show(i + 1), 2000);
  }
  show(0);
});
$('stop').addEventListener('click', () => { reset(); status('Altyazı durduruldu.'); });
$('start').disabled = !Recognition;
if (!Recognition) status('Bu tarayıcıda mikrofonla altyazı desteklenmiyor. Örneği deneyebilirsin.');
$('start').addEventListener('click', () => {
  if (!Recognition) return;
  if (!confirm('Mikrofon sesi konuşma tanıma için tarayıcı sağlayıcısına gönderilebilir. Devam edilsin mi?')) return;
  reset();
  const active = recognition = new Recognition();
  active.lang = $('lang').value;
  active.continuous = true;
  active.interimResults = true;
  active.onresult = event => {
    if (recognition !== active) return;
    const line = currentCaption(event);
    if (line) caption(line);
  };
  active.onerror = event => {
    if (recognition !== active) return;
    recognition = undefined;
    reset();
    status('Konuşma tanıma hatası: ' + event.error);
  };
  active.onend = () => {
    if (recognition !== active) return;
    recognition = undefined;
    reset();
    status('Mikrofon oturumu bitti. Yeniden başlatabilirsin.');
  };
  try { active.start(); status('Mikrofon oturumu başlatılıyor…'); }
  catch { recognition = undefined; reset(); status('Mikrofon başlatılamadı. Tarayıcı izinlerini kontrol et.'); return; }
  active.onstart = () => { if (recognition === active) status('Mikrofon dinliyor.'); };
  $('stop').disabled = false;
  $('start').disabled = true;
});
window.addEventListener('pagehide', () => reset());
