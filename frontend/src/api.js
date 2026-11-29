// Client HTTP unique pour l'API FastAPI (Brief 3).
import axios from 'axios'

const api = axios.create({
  baseURL: import.meta.env.VITE_API_URL || 'http://localhost:8000',
  timeout: 8000,
})

// L'API ne pose pas d'en-tête Cache-Control : sans anti-cache, le navigateur
// resserv les mêmes positions et les ambulances semblent immobiles.
const optionsLecture = (signal) => ({ signal, params: { _: Date.now() } })

// Une seule passe lit toutes les couches nécessaires à la carte et au panneau.
export async function chargerDonnees(signal) {
  const [ambulances, hopitaux, communes, incidents, stats] = await Promise.all([
    api.get('/ambulances', optionsLecture(signal)),
    api.get('/hopitaux', optionsLecture(signal)),
    api.get('/communes', optionsLecture(signal)),
    api.get('/incidents?limit=12', optionsLecture(signal)),
    api.get('/stats', optionsLecture(signal)),
  ])

  return {
    ambulances: ambulances.data.features,
    hopitaux: hopitaux.data.features,
    communes: communes.data.features,
    incidents: incidents.data.features,
    stats: stats.data,
  }
}

export async function creerIncident({ lon, lat, gravite }) {
  const reponse = await api.post('/incidents', { lon, lat, gravite })
  return reponse.data
}

// Traduit une erreur axios en message lisible pour l'utilisateur.
export function messageErreur(error, contexte = 'lecture') {
  if (error.code === 'ERR_CANCELED') return ''

  if (!error.response) {
    return contexte === 'creation'
      ? 'API injoignable : l’incident n’a pas été créé. Vérifiez le service api-ambulances.'
      : 'API injoignable : vérifiez que le service api-ambulances tourne sur le port 8000.'
  }

  const detail = error.response.data?.detail
  const texte = Array.isArray(detail)
    ? detail.map((d) => d.msg).join(' ; ')
    : typeof detail === 'string'
      ? detail
      : ''

  if (error.response.status === 422) {
    return contexte === 'creation'
      ? `Point hors zone ou gravité invalide : ${texte}`
      : `Données refusées par l’API : ${texte}`
  }

  if (texte) return `Erreur API (${error.response.status}) : ${texte}`
  return `Erreur API (${error.response.status}) — ${contexte === 'creation' ? 'création impossible' : 'lecture impossible'}.`
}
