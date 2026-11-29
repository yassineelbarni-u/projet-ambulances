// Carte Leaflet : couches réelles + tracé de l'affectation courante.
import { Fragment } from 'react'
import {
  CircleMarker,
  MapContainer,
  Polygon,
  Polyline,
  TileLayer,
  Tooltip,
  useMapEvents,
} from 'react-leaflet'
import 'leaflet/dist/leaflet.css'
import { formaterDistance } from '../format.js'

const CENTRE = [33.5731, -7.5898] // Casablanca

// Transforme le clic Leaflet en {lat, lon} pour App (Leaflet donne déjà le WGS84).
function GestionnaireClic({ onClic }) {
  useMapEvents({
    click(e) {
      onClic({ lat: e.latlng.lat, lon: e.latlng.lng })
    },
  })
  return null
}

function ContoursCommunes({ communes }) {
  return communes.flatMap((feature) => {
    const { type, coordinates } = feature.geometry
    const polygones = type === 'Polygon' ? [coordinates] : coordinates

    return polygones.map((anneaux, index) => (
      <Polygon
        key={`${feature.properties.id_commune}-${index}`}
        positions={anneaux}
        pathOptions={{ color: '#334155', weight: 1.5, fillOpacity: 0.02 }}
      >
        <Tooltip>{feature.properties.nom}</Tooltip>
      </Polygon>
    ))
  })
}

function TracéAffectation({ affectation }) {
  if (!affectation) return null

  const { incident, ambulances, hopital } = affectation
  const origine = [incident.lat, incident.lon]

  return (
    <Fragment>
      {ambulances.map((a) => (
        <Fragment key={a.id_ambulance}>
          <Polyline
            positions={[origine, [a.lat, a.lon]]}
            pathOptions={{ color: '#0284c7', weight: 3, opacity: 0.85 }}
          >
            <Tooltip permanent direction="center">
              {`${a.rang} · ${formaterDistance(a.distance_m)}`}
            </Tooltip>
          </Polyline>
          <CircleMarker
            center={[a.lat, a.lon]}
            radius={13}
            pathOptions={{
              color: '#0284c7',
              weight: 3,
              fillColor: '#bae6fd',
              fillOpacity: 0.35,
            }}
          >
            <Tooltip permanent direction="top" offset={[0, -8]}>
              {`${a.rang} · ${a.id_ambulance} · ${formaterDistance(a.distance_m)}`}
            </Tooltip>
          </CircleMarker>
        </Fragment>
      ))}

      {hopital && (
        <Polyline
          positions={[origine, [hopital.lat, hopital.lon]]}
          pathOptions={{ color: '#7c3aed', weight: 3, dashArray: '7 6' }}
        >
          <Tooltip permanent direction="center">
            {`Hôpital · ${formaterDistance(hopital.distance_m)}`}
          </Tooltip>
        </Polyline>
      )}

      <CircleMarker
        center={origine}
        radius={9}
        pathOptions={{ color: '#7f1d1d', weight: 3, fillColor: '#ef4444', fillOpacity: 1 }}
      >
        <Tooltip permanent direction="top" offset={[0, -8]}>
          {`Incident #${affectation.id_incident}`}
        </Tooltip>
      </CircleMarker>
    </Fragment>
  )
}

export default function Carte({ communes, hopitaux, ambulances, incidents, affectation, onClic }) {
  return (
    <MapContainer center={CENTRE} zoom={12} scrollWheelZoom className="carte">
      <TileLayer
        attribution='&copy; <a href="https://www.openstreetmap.org/copyright">contributeurs OpenStreetMap</a> — ODbL'
        url="https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png"
      />

      <ContoursCommunes communes={communes} />

      {hopitaux.map((h) => (
        <CircleMarker
          key={h.properties.id_hopital}
          center={[
            h.geometry.coordinates[1],
            h.geometry.coordinates[0],
          ]}
          radius={7}
          pathOptions={{ color: '#ffffff', weight: 2, fillColor: '#7c3aed', fillOpacity: 1 }}
        >
          <Tooltip>{h.properties.nom || 'Hôpital sans nom OSM'}</Tooltip>
        </CircleMarker>
      ))}

      {ambulances.map((a) => {
        const libre = a.properties.statut === 'libre'
        return (
          <CircleMarker
            key={a.properties.id_ambulance}
            center={[
              a.geometry.coordinates[1],
              a.geometry.coordinates[0],
            ]}
            radius={6}
            pathOptions={{
              color: '#ffffff',
              weight: 1.5,
              fillColor: libre ? '#16a34a' : '#dc2626',
              fillOpacity: 1,
            }}
          >
            <Tooltip>{`Ambulance ${a.properties.id_ambulance} — ${a.properties.statut}`}</Tooltip>
          </CircleMarker>
        )
      })}

      {incidents.map((i) => (
        <CircleMarker
          key={i.properties.id_incident}
          center={[
            i.geometry.coordinates[1],
            i.geometry.coordinates[0],
          ]}
          radius={5}
          pathOptions={{ color: '#9a3412', weight: 1.5, fillColor: '#fb923c', fillOpacity: 0.9 }}
        >
          <Tooltip>
            {`Incident #${i.properties.id_incident} · gravité ${i.properties.gravite} · ${i.properties.commune || 'hors commune'}`}
          </Tooltip>
        </CircleMarker>
      ))}

      <TracéAffectation affectation={affectation} />
      <GestionnaireClic onClic={onClic} />
    </MapContainer>
  )
}
