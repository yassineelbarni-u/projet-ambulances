import { useCallback, useEffect, useState } from 'react'
import Carte from './components/Carte.jsx'
import PanneauAffectations from './components/PanneauAffectations.jsx'
import { chargerDonnees, creerIncident, messageErreur } from './api.js'
import './App.css'

const INTERVALLE_MS = 2000 // le simulateur émet une position toutes les 2 s

const DONNEES_VIDES = {
  ambulances: [],
  hopitaux: [],
  communes: [],
  incidents: [],
  stats: null,
}

export default function App() {
  const [donnees, setDonnees] = useState(DONNEES_VIDES)
  const [affectation, setAffectation] = useState(null)
  const [gravite, setGravite] = useState(2)
  const [erreur, setErreur] = useState('')
  const [envoi, setEnvoi] = useState(false)
  const [derniereMaj, setDerniereMaj] = useState(null)

  const rafraichir = useCallback(async (signal) => {
    try {
      const resultat = await chargerDonnees(signal)
      setDonnees(resultat)
      setErreur('')
      setDerniereMaj(new Date())
    } catch (error) {
      if (error.code !== 'ERR_CANCELED') setErreur(messageErreur(error))
    }
  }, [])

  useEffect(() => {
    // Un seul intervalle par montage : StrictMode démonte/remonte, le cleanup
    // annule la boucle précédente (et les requêtes en vol) avant le nouveau montage.
    const controller = new AbortController()
    const lireSiActif = () => {
      if (!controller.signal.aborted) rafraichir(controller.signal)
    }
    // Première lecture différée d'une frame (pas de setState synchrone dans l'effet).
    const animation = requestAnimationFrame(lireSiActif)
    const intervalle = setInterval(lireSiActif, INTERVALLE_MS)

    return () => {
      cancelAnimationFrame(animation)
      clearInterval(intervalle)
      controller.abort()
    }
  }, [rafraichir])

  const declencherIncident = useCallback(
    async ({ lat, lon }) => {
      if (envoi) return
      setEnvoi(true)
      setErreur('')

      try {
        const reponse = await creerIncident({ lon, lat, gravite })
        setAffectation(reponse)
        await rafraichir() // stats et incidents reflètent le nouvel incident

        if (reponse.ambulances?.length === 0) {
          setErreur('Aucune ambulance libre : l’incident est créé mais aucune affectation n’est possible.')
        } else if (reponse.hors_commune) {
          setErreur(reponse.message || 'Point hors de toute commune : id_commune = NULL.')
        }
      } catch (error) {
        if (error.code !== 'ERR_CANCELED') {
          setErreur(messageErreur(error, 'creation'))
        }
      } finally {
        setEnvoi(false)
      }
    },
    [envoi, gravite, rafraichir],
  )

  return (
    <div className="application">
      <PanneauAffectations
        gravite={gravite}
        setGravite={setGravite}
        stats={donnees.stats}
        affectation={affectation}
        erreur={erreur}
        envoi={envoi}
        derniereMaj={derniereMaj}
      />
      <main className="zone-carte">
        <Carte
          communes={donnees.communes}
          hopitaux={donnees.hopitaux}
          ambulances={donnees.ambulances}
          incidents={donnees.incidents}
          affectation={affectation}
          onClic={declencherIncident}
        />
      </main>
    </div>
  )
}
