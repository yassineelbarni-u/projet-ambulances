# Frontend React — Brief 4

Carte Leaflet du réseau en direct, avec création d’incident par clic et
affectation immédiate (API FastAPI du Brief 3).

## Lancement

```bash
cd ~/projet-ambulances/frontend
cat .env                  # VITE_API_URL=http://localhost:8000
npm run dev               # http://localhost:5173
npm run lint && npm run build
```

L’API (`docker compose up -d --build api`), le simulateur, Kafka et Spark doivent
tourner. Aucune dépendance lourde ajoutée : uniquement React, Vite, Leaflet,
react-leaflet et axios déjà présents.

## Organisation

| Fichier | Rôle |
|---|---|
| `src/App.jsx` | état partagé, boucle de rafraîchissement (2 s), gestion du clic |
| `src/components/Carte.jsx` | communes, hôpitaux, ambulances, incidents, tracés |
| `src/components/PanneauAffectations.jsx` | gravité, compteurs, détails de l’affectation, erreurs |
| `src/components/Legende.jsx` | légende des couleurs |
| `src/api.js` | client axios (URL depuis `.env`), messages d’erreur |
| `src/format.js` | formatage m / km |
| `captures/` | 3 captures d’écran pour le rapport |

## Points techniques

- **CircleMarker partout** : aucune icône par défaut de Leaflet, donc pas
  d’images manquantes avec Vite. `leaflet/dist/leaflet.css` est importé dans
  `Carte.jsx`. Fond OSM avec attribution © contributeurs OpenStreetMap — ODbL.
- **Couleurs** : vert = libre, rouge = occupée, orange = incident récent,
  violet = hôpital. Lignes bleues numérotées 1/2/3 vers les ambulances avec la
  distance, ligne violette pointillée vers l’hôpital.
- **Une seule boucle** : `useEffect` crée un `setInterval`, le `cleanup` fait
  `clearInterval` + `abort()` des requêtes en vol. Sous `StrictMode`, le
  démontage/remontage annule la première boucle avant la seconde. Mesure :
  **6 requêtes `/ambulances` en 12 s**, soit 1 initiale + 6 ticks, pas de
  doublage.
- **Anti-cache** : l’API ne renvoie pas d’en-tête `Cache-Control` ; sans
  paramètre anti-cache le navigateur resservait les mêmes positions et les
  ambulances paraissaient immobiles. `api.js` ajoute `_=<timestamp>` aux GET
  (paramètre ignoré par FastAPI). Aucune modification de l’API n’a été faite.
- **Clic traversant** : les couches Leaflet laissent le clic bubbler jusqu’à la
  carte, y compris à l’intérieur des polygones de communes. Le gravité choisi
  (1, 2 ou 3) est envoyé avec `lon`/`lat` dans `POST /incidents`.
- **Erreurs lisibles** : API injoignable, point hors zone / gravité invalide
  (422), aucune ambulance libre. Les dernières données connues restent
  affichées si l’API tombe, l’interface ne plante pas.

## Validation effectuée

| Contrôle | Résultat |
|---|---|
| `npm run lint` | passe, 0 erreur |
| `npm run build` | passe (`dist/`, 440 Ko de JS) |
| Couches affichées | 16 communes, 50 hôpitaux, 50 ambulances, incidents récents |
| Rafraîchissement | chemins SVG des marqueurs modifiés entre deux lectures espacées de 2,6 s |
| Boucle Réseau | 6 requêtes en 12 s = une seule boucle active |
| Clic sur la carte | incident #1093 créé, 3 lignes numérotées + 1 ligne hôpital |
| Distances panneau vs API | `1,01 km / 1,42 km / 1,95 km` **identiques** à la réponse de `/incidents/1093/affectation` ; hôpital `702 m` identique |
| API arrêtée (requêtes bloquées dans le navigateur) | message « API injoignable : vérifiez que le service api-ambulances tourne sur le port 8000. », aucune erreur JS |
| Captures | `captures/01_reseau_en_direct.png`, `02_avec_affectation.png`, `03_api_injoignable.png` (1600 × 900) |
| Pipeline | simulateur PID 382375 et job Spark inchangés, `erreurs_spark=0` |

Le test « API arrêtée » a été fait en bloquant les requêtes côté navigateur,
sans arrêter le conteneur : le service reste disponible pour la démo.
