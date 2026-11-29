// Légende des couleurs de la carte.
export default function Legende() {
  return (
    <section className="bloc legende">
      <h2>Légende</h2>
      <ul>
        <li><span className="pastille verte" /> Ambulance libre</li>
        <li><span className="pastille rouge" /> Ambulance occupée</li>
        <li><span className="pastille orange" /> Incident récent</li>
        <li><span className="pastille violet" /> Hôpital</li>
        <li><span className="ligne bleue" /> Ambulances affectées (1, 2, 3)</li>
        <li><span className="ligne violette pointillee" /> Ligne vers l’hôpital</li>
      </ul>
      <p className="credits">Fond © contributeurs OpenStreetMap — licence ODbL.</p>
    </section>
  )
}
