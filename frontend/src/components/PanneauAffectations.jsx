// Panneau latéral : gravité, compteurs, affectation courante, messages.
import { formaterDistance } from '../format.js'
import Legende from './Legende.jsx'

function Compteur({ libelle, valeur, couleur }) {
  return (
    <div className="compteur">
      <span className="compteur-valeur" style={{ color: couleur }}>{valeur ?? '—'}</span>
      <span className="compteur-libelle">{libelle}</span>
    </div>
  )
}

export default function PanneauAffectations({
  gravite,
  setGravite,
  stats,
  affectation,
  erreur,
  envoi,
  derniereMaj,
}) {
  return (
    <aside className="panneau">
      <header className="panneau-header">
        <h1>Ambulances Casablanca</h1>
        <p>Réseau en direct — PostGIS · Kafka · Spark</p>
      </header>

      <section className="bloc">
        <label htmlFor="gravite">Gravité du prochain incident</label>
        <div className="gravite">
          {[1, 2, 3].map((niveau) => (
            <button
              key={niveau}
              type="button"
              className={niveau === gravite ? 'actif' : ''}
              onClick={() => setGravite(niveau)}
              aria-pressed={niveau === gravite}
            >
              {niveau}
            </button>
          ))}
        </div>
        <p className="astuce">Cliquez ensuite sur la carte pour créer l’incident.</p>
      </section>

      {erreur && <div className="alerte" role="alert">{erreur}</div>}
      {envoi && <div className="attente">Affectation en cours…</div>}

      <section className="bloc">
        <h2>Compteurs</h2>
        <div className="compteurs">
          <Compteur libelle="Libres" valeur={stats?.libres} couleur="#16a34a" />
          <Compteur libelle="Occupées" valeur={stats?.occupees} couleur="#dc2626" />
          <Compteur libelle="Incidents" valeur={stats?.incidents} couleur="#f97316" />
          <Compteur libelle="Positions" valeur={stats?.positions} couleur="#0284c7" />
        </div>
        <p className="astuce">
          {derniereMaj
            ? `Actualisé à ${derniereMaj.toLocaleTimeString('fr-FR')} · toutes les 2 s`
            : 'Connexion en cours…'}
        </p>
      </section>

      <section className="bloc affectation">
        <h2>Dernière affectation</h2>
        {!affectation && <p className="vide">Aucun incident déclenché depuis l’interface.</p>}

        {affectation && (
          <>
            <p className="incident-titre">
              Incident #{affectation.id_incident} · gravité {affectation.gravite}
            </p>
            <p className="sous-titre">
              {affectation.commune || 'Hors de toute commune (id_commune = NULL)'}
            </p>
            {affectation.hors_commune && (
              <p className="alerte leger">{affectation.message}</p>
            )}

            {affectation.hopital && (
              <div className="hopital">
                <span className="pastille-violet" />
                <span>{affectation.hopital.nom || 'Hôpital sans nom'}</span>
                <strong>{formaterDistance(affectation.hopital.distance_m)}</strong>
              </div>
            )}

            <ol className="ambulances-affectees">
              {affectation.ambulances.map((a) => (
                <li key={a.id_ambulance}>
                  <span className="rang">{a.rang}</span>
                  <span className="nom">Ambulance {a.id_ambulance}</span>
                  <strong>{formaterDistance(a.distance_m)}</strong>
                </li>
              ))}
            </ol>

            {affectation.ambulances.length === 0 && (
              <p className="alerte leger">{affectation.message}</p>
            )}
            {affectation.message && affectation.ambulances.length > 0 && !affectation.hors_commune && (
              <p className="alerte leger">{affectation.message}</p>
            )}
          </>
        )}
      </section>

      <Legende />
    </aside>
  )
}
