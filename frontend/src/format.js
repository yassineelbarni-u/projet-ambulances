// Affichage des distances renvoyées par l'API (en mètres).
export function formaterDistance(distance) {
  if (distance == null) return '—'
  if (distance < 1000) return `${Math.round(distance)} m`
  return `${(distance / 1000).toFixed(2)} km`
}
