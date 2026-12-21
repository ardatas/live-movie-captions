export function currentCaption(event) {
  const finals = [];
  const interim = [];
  for (let i = event.resultIndex; i < event.results.length; i++) {
    const result = event.results[i];
    const text = result[0]?.transcript?.trim();
    if (text) (result.isFinal ? finals : interim).push(text);
  }
  return [...finals, ...interim].join(" ");
}

export const demoCues = [
  "İlk altyazı burada görünecek.",
  "Konuşma devam ederken satır güncellenir.",
  "Bu örnek mikrofona erişmez."
];
