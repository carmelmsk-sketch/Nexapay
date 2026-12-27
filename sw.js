// Réseau d’abord ; seule la page est gardée pour le hors-ligne, jamais les données des comptes
const CACHE="nexapay-v2";
self.addEventListener("fetch",e=>{
 if(e.request.mode!=="navigate")return;
 e.respondWith(fetch(e.request).then(r=>{const c=r.clone();caches.open(CACHE).then(k=>k.put("./",c));return r}).catch(()=>caches.match("./")));
});
