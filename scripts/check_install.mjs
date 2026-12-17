// Kurulum kontrolü: Node sürümü, bağımlılıklar ve Supabase bağlantısı
// Kullanım: npm run check
import fs from "node:fs";

let ok = true;
const pass = (m) => console.log(`  ✓ ${m}`);
const fail = (m) => {
  ok = false;
  console.log(`  ✗ ${m}`);
};

console.log("Nöron — kurulum kontrolü\n");

const major = Number(process.versions.node.split(".")[0]);
if (major >= 20) pass(`Node.js ${process.versions.node}`);
else fail(`Node.js ${process.versions.node} (20 veya üstü gerekli)`);

for (const dep of ["next", "react", "@supabase/supabase-js", "@supabase/ssr"]) {
  if (fs.existsSync(`node_modules/${dep}/package.json`)) pass(`${dep} kurulu`);
  else fail(`${dep} eksik — npm install çalıştırın`);
}

const env = {};
if (fs.existsSync(".env.local")) {
  for (const line of fs.readFileSync(".env.local", "utf8").split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*"?([^"]*)"?\s*$/);
    if (m) env[m[1]] = m[2];
  }
  pass(".env.local bulundu");
} else fail(".env.local yok — .env.example dosyasını kopyalayın");

const url = env.NEXT_PUBLIC_SUPABASE_URL;
const key = env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
if (!url || !key) fail("NEXT_PUBLIC_SUPABASE_URL ve NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY tanımlı olmalı");
else {
  try {
    const r = await fetch(`${url}/rest/v1/rpc/check_deadlines`, {
      method: "POST",
      headers: { apikey: key, "Content-Type": "application/json" },
      body: "{}",
    });
    // Oturumsuz çağrı yetki hatası vermeli (401/403/404 değil 42501): fonksiyon var demektir
    const body = await r.text();
    if (r.status === 404 || body.includes("PGRST202")) fail("Supabase'e ulaşıldı ama şema kurulmamış — supabase/schema.sql çalıştırın");
    else pass(`Supabase bağlantısı (${new URL(url).host}) ve şema mevcut`);
  } catch (e) {
    fail(`Supabase'e ulaşılamadı: ${e.message}`);
  }
}

console.log(ok ? "\nHer şey hazır. npm run dev ile başlatın." : "\nYukarıdaki sorunları giderin.");
process.exit(ok ? 0 : 1);
