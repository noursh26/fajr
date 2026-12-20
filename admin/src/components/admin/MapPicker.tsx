"use client";

import "leaflet/dist/leaflet.css";
import { useEffect, useRef, useState } from "react";
import type * as Leaflet from "leaflet";
import { Crosshair, Layers, Loader2, MapPin, Search } from "lucide-react";

export interface LatLng {
  lat: number;
  lng: number;
}

interface PlaceHit {
  display_name: string;
  lat: string;
  lon: string;
  address?: Record<string, string>;
}

const TILES = {
  map: {
    url: "https://tile.openstreetmap.org/{z}/{x}/{y}.png",
    attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>',
  },
  satellite: {
    url: "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}",
    attribution: "Tiles &copy; Esri",
  },
} as const;

function textLabel(name: string) {
  const span = document.createElement("span");
  span.textContent = name;
  return span;
}

function tiles(L: typeof Leaflet, type: keyof typeof TILES) {
  const source = TILES[type];
  return L.tileLayer(source.url, { attribution: source.attribution, referrerPolicy: "origin", maxZoom: 19 });
}

function pinIcon(L: typeof Leaflet, color = "#15242f", size = 38) {
  return L.divIcon({
    className: "fajr-map-pin",
    iconSize: [size, size],
    iconAnchor: [size / 2, size],
    html: `<div><svg width="${size}" height="${size}" viewBox="0 0 24 24"><path fill="${color}" stroke="#fff2d8" stroke-width="1.2" d="M12 2a7 7 0 0 0-7 7c0 5.2 7 13 7 13s7-7.8 7-13a7 7 0 0 0-7-7z"/><path fill="#f4bb70" d="M12 5.6l1.2 2.4 2.6.4-1.9 1.8.5 2.6L12 11.6l-2.4 1.2.5-2.6-1.9-1.8 2.6-.4z"/></svg></div>`,
  });
}

function cityFrom(address?: Record<string, string>): string | undefined {
  if (!address) return undefined;
  return address.city || address.town || address.village || address.suburb || address.county || address.state;
}

/**
 * Pick a mosque location on a real map instead of typing coordinates:
 * search a place, click the map or drag the pin, switch to satellite to see the building,
 * and watch the geofence circle that students must be inside.
 */
export default function MapPicker({
  value,
  radius,
  onChange,
  onPlace,
  others = [],
  height = 360,
}: {
  value: LatLng | null;
  radius: number;
  onChange: (v: LatLng) => void;
  onPlace?: (info: { city?: string; label?: string }) => void;
  others?: { id: number; name: string; lat: number; lng: number }[];
  height?: number;
}) {
  const host = useRef<HTMLDivElement>(null);
  const mapRef = useRef<Leaflet.Map | null>(null);
  const leafletRef = useRef<typeof Leaflet | null>(null);
  const markerRef = useRef<Leaflet.Marker | null>(null);
  const circleRef = useRef<Leaflet.Circle | null>(null);
  const tileRef = useRef<Leaflet.TileLayer | null>(null);
  const pendingCenter = useRef<LatLng | null>(null);
  const othersRef = useRef<Leaflet.LayerGroup | null>(null);
  const onChangeRef = useRef(onChange);
  const onPlaceRef = useRef(onPlace);
  const [ready, setReady] = useState(false);
  const [layer, setLayer] = useState<keyof typeof TILES>("map");
  const [query, setQuery] = useState("");
  const [hits, setHits] = useState<PlaceHit[]>([]);
  const [searching, setSearching] = useState(false);
  const [searchError, setSearchError] = useState<string | null>(null);
  const [tileError, setTileError] = useState(false);
  const [locating, setLocating] = useState(false);

  useEffect(() => {
    onChangeRef.current = onChange;
    onPlaceRef.current = onPlace;
  }, [onChange, onPlace]);

  async function reverse(p: LatLng) {
    if (!onPlaceRef.current) return;
    try {
      const res = await fetch(
        `https://nominatim.openstreetmap.org/reverse?format=jsonv2&accept-language=ar&lat=${p.lat}&lon=${p.lng}`,
        { referrerPolicy: "origin", headers: { Accept: "application/json" } }
      );
      const data = (await res.json()) as PlaceHit;
      onPlaceRef.current?.({ city: cityFrom(data.address), label: data.display_name });
    } catch {
      /* reverse lookup is a convenience only */
    }
  }

  // Create the map once.
  useEffect(() => {
    let disposed = false;
    (async () => {
      const L = await import("leaflet");
      if (disposed || !host.current || mapRef.current) return;
      leafletRef.current = L;
      const selected = pendingCenter.current ?? value;
      const start = selected ?? { lat: 31.9539, lng: 35.9106 };
      const map = L.map(host.current, { zoomControl: false, attributionControl: true }).setView([start.lat, start.lng], selected ? 17 : 12);
      L.control.zoom({ position: "bottomleft" }).addTo(map);

      othersRef.current = L.layerGroup().addTo(map);
      map.on("click", (e: Leaflet.LeafletMouseEvent) => {
        const p = { lat: +e.latlng.lat.toFixed(7), lng: +e.latlng.lng.toFixed(7) };
        onChangeRef.current(p);
        reverse(p);
      });
      mapRef.current = map;
      setReady(true);
      // Leaflet measures its box once; re-measure after the drawer animation finishes.
      setTimeout(() => { if (!disposed) map.invalidateSize(); }, 360);
    })();
    return () => {
      disposed = true;
      mapRef.current?.remove();
      mapRef.current = null;
      markerRef.current = null;
      circleRef.current = null;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // Keep pin + geofence circle in sync with the chosen point and radius.
  useEffect(() => {
    const L = leafletRef.current;
    const map = mapRef.current;
    if (!ready || !L || !map) return;
    if (!value) {
      markerRef.current?.remove();
      circleRef.current?.remove();
      markerRef.current = null;
      circleRef.current = null;
      return;
    }
    const ll: [number, number] = [value.lat, value.lng];
    if (!markerRef.current) {
      markerRef.current = L.marker(ll, { draggable: true, icon: pinIcon(L), keyboard: true, title: "موقع المسجد" }).addTo(map);
      markerRef.current.on("dragend", () => {
        const p = markerRef.current!.getLatLng();
        const v = { lat: +p.lat.toFixed(7), lng: +p.lng.toFixed(7) };
        onChangeRef.current(v);
        reverse(v);
      });
    } else {
      markerRef.current.setLatLng(ll);
    }
    if (!circleRef.current) {
      circleRef.current = L.circle(ll, { radius, color: "#95521e", weight: 2, fillColor: "#f4bb70", fillOpacity: 0.18 }).addTo(map);
    } else {
      circleRef.current.setLatLng(ll).setRadius(radius);
    }
  }, [value, radius, ready]);

  // Context: the other mosques, so duplicates are obvious.
  useEffect(() => {
    const L = leafletRef.current;
    if (!ready || !L || !othersRef.current) return;
    othersRef.current.clearLayers();
    others.forEach((m) =>
      L.circleMarker([m.lat, m.lng], { radius: 6, color: "#15242f", weight: 2, fillColor: "#b9dfcd", fillOpacity: 1 })
        .bindTooltip(textLabel(m.name), { direction: "top" })
        .addTo(othersRef.current!)
    );
  }, [others, ready]);

  useEffect(() => {
    const L = leafletRef.current;
    const map = mapRef.current;
    if (!ready || !L || !map) return;

    const source = tiles(L, layer);
    tileRef.current = source;
    source.once("tileerror", () => {
      if (tileRef.current !== source) return;
      if (layer === "map") setLayer("satellite");
      setTileError(true);
    }).addTo(map);
    return () => { source.off("tileerror"); source.remove(); };
  }, [layer, ready]);

  async function search(e?: React.FormEvent) {
    e?.preventDefault();
    const q = query.trim();
    const pair = q.split(/[,،]/).map((v) => v.trim());
    if (pair.length === 2 && pair.every(v => /^-?\d+(?:\.\d+)?$/.test(v))) {
      const [lat, lng] = pair.map(Number);
      if (Math.abs(lat) > 90 || Math.abs(lng) > 180) {
        setSearchError("تحقّق من خط العرض وخط الطول.");
        return;
      }
      pendingCenter.current = {lat, lng};
      onChange({lat, lng});
      setSearchError(null);
      setHits([]);
      mapRef.current?.setView([lat, lng], 17);
      return;
    }
    if (q.length < 2 || searching) return;
    setSearching(true);
    setSearchError(null);
    try {
      const res = await fetch(
        `https://nominatim.openstreetmap.org/search?format=jsonv2&addressdetails=1&accept-language=ar&limit=6&q=${encodeURIComponent(q)}`,
        { referrerPolicy: "origin", headers: { Accept: "application/json" } }
      );
      const data = (await res.json()) as PlaceHit[];
      setHits(data);
      if (data.length === 0) setSearchError("لم نجد مكاناً بهذا الاسم — جرّب اسم الحي أو المدينة.");
    } catch {
      setSearchError("تعذّر البحث الآن. يمكنك النقر مباشرة على الخريطة.");
    } finally {
      setSearching(false);
    }
  }

  function choose(hit: PlaceHit) {
    const p = { lat: +(+hit.lat).toFixed(7), lng: +(+hit.lon).toFixed(7) };
    onChange(p);
    onPlace?.({ city: cityFrom(hit.address), label: hit.display_name });
    mapRef.current?.flyTo([p.lat, p.lng], 18, { duration: 0.9 });
    setHits([]);
  }

  function locateMe() {
    if (!navigator.geolocation) { setSearchError("الموقع غير متاح. أدخل الإحداثيات أو حدّد المكان على الخريطة."); return; }
    setLocating(true);
    navigator.geolocation.getCurrentPosition(
      (pos) => {
        const p = { lat: +pos.coords.latitude.toFixed(7), lng: +pos.coords.longitude.toFixed(7) };
        onChange(p);
        reverse(p);
        mapRef.current?.flyTo([p.lat, p.lng], 18, { duration: 0.9 });
        setLocating(false);
      },
      () => { setLocating(false); setSearchError("تعذّر تحديد موقعك. اسمح بالوصول للموقع أو أدخل الإحداثيات."); },
      { enableHighAccuracy: true, timeout: 10000 }
    );
  }

  return (
    <div className="space-y-2">
      <form onSubmit={search} className="relative">
        <Search className="pointer-events-none absolute inset-y-0 my-auto h-4 w-4 text-[var(--dusk)]" style={{ insetInlineStart: 14 }} />
        <input
          dir="auto"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder="اسم المسجد أو الحي أو الإحداثيات"
          className="fajr-input"
          style={{ paddingInlineStart: 38, paddingInlineEnd: 90 }}
          aria-label="بحث عن مكان على الخريطة"
        />
        <button type="submit" className="fajr-btn fajr-btn-dark absolute inset-y-1 !min-h-0 !px-3 !py-0" style={{ insetInlineEnd: 4 }}>
          {searching ? <Loader2 className="h-4 w-4 animate-spin" /> : "بحث"}
        </button>
        {hits.length > 0 && (
          <ul className="fajr-pop-in absolute inset-x-0 top-full z-[1000] mt-1 max-h-64 overflow-y-auto rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] p-1 shadow-xl">
            {hits.map((h) => (
              <li key={`${h.lat},${h.lon}`}>
                <button type="button" onClick={() => choose(h)} className="flex w-full items-start gap-2 rounded-[10px] px-3 py-2 text-start text-xs leading-5 hover:bg-[var(--sand-panel)]">
                  <MapPin className="mt-0.5 h-3.5 w-3.5 shrink-0 text-[var(--accent-light)]" />
                  {h.display_name}
                </button>
              </li>
            ))}
          </ul>
        )}
      </form>
      <p className="text-xs text-[var(--dusk)]">يمكنك لصق الإحداثيات مباشرةً، مثال <bdi>31.9539, 35.9106</bdi></p>
      {tileError && <p role="status" className="text-xs">تعذّر تحميل بعض الصور. جرّب الطبقة الأخرى أو أدخل الإحداثيات.</p>}
      {searchError && <p className="text-[11px] font-bold text-[var(--crimson)]">{searchError}</p>}

      <div className="relative overflow-hidden rounded-[18px] border border-[var(--border)]" style={{ height }}>
        <div ref={host} className="h-full w-full" aria-label="خريطة اختيار موقع المسجد" />
        {!ready && <div className="fajr-skeleton absolute inset-0" />}
        <div className="absolute top-2 z-[500] flex flex-col gap-1.5" style={{ insetInlineEnd: 8 }}>
          <button
            type="button"
            onClick={() => {setTileError(false); setLayer(layer === "map" ? "satellite" : "map");}}
            className="fajr-press inline-flex items-center gap-1.5 rounded-[12px] bg-[var(--ivory)] px-3 py-2 text-[11px] font-bold text-[var(--night)] shadow"
          >
            <Layers className="h-3.5 w-3.5" />
            {layer === "map" ? "قمر صناعي" : "خريطة"}
          </button>
          <button
            type="button"
            onClick={locateMe}
            className="fajr-press inline-flex items-center gap-1.5 rounded-[12px] bg-[var(--ivory)] px-3 py-2 text-[11px] font-bold text-[var(--night)] shadow"
          >
            {locating ? <Loader2 className="h-3.5 w-3.5 animate-spin" /> : <Crosshair className="h-3.5 w-3.5" />}
            موقعي
          </button>
        </div>
        {!value && ready && (
          <div className="pointer-events-none absolute inset-x-0 bottom-3 z-[500] mx-auto w-fit rounded-full bg-[var(--night)]/85 px-4 py-2 text-xs font-bold text-[var(--ivory)]">
            انقر على مكان المسجد لتثبيت الدبوس
          </div>
        )}
      </div>
      <div className="flex flex-wrap items-center justify-between gap-2 text-[11px] text-[var(--dusk)]">
        <span>اسحب الدبوس لضبط الموقع بدقة · الدائرة = نطاق التسجيل ({radius} م)</span>
        {value && (
          <span dir="ltr" className="font-mono">
            {value.lat.toFixed(6)}, {value.lng.toFixed(6)}
          </span>
        )}
      </div>
    </div>
  );
}

/** Read-only overview map of all mosques (clicking a pin selects it). */
export function MosquesOverviewMap({
  mosques,
  selectedId,
  onSelect,
  height = 300,
}: {
  mosques: { id: number; name: string; lat: number; lng: number; radius: number; test: boolean }[];
  selectedId?: number | null;
  onSelect?: (id: number) => void;
  height?: number;
}) {
  const host = useRef<HTMLDivElement>(null);
  const mapRef = useRef<Leaflet.Map | null>(null);
  const leafletRef = useRef<typeof Leaflet | null>(null);
  const groupRef = useRef<Leaflet.FeatureGroup | null>(null);
  const onSelectRef = useRef(onSelect);
  const [ready, setReady] = useState(false);

  useEffect(() => {
    onSelectRef.current = onSelect;
  }, [onSelect]);

  useEffect(() => {
    let disposed = false;
    (async () => {
      const L = await import("leaflet");
      if (disposed || !host.current || mapRef.current) return;
      leafletRef.current = L;
      const map = L.map(host.current, { zoomControl: false, scrollWheelZoom: false }).setView([31.95, 35.91], 8);
      L.control.zoom({ position: "bottomleft" }).addTo(map);
      const base = tiles(L, "map");
      base.once("tileerror", () => {
        if (disposed) return;
        base.remove();
        tiles(L, "satellite").addTo(map);
      }).addTo(map);
      groupRef.current = L.featureGroup().addTo(map);
      mapRef.current = map;
      setReady(true);
    })();
    return () => {
      disposed = true;
      mapRef.current?.remove();
      mapRef.current = null;
    };
  }, []);

  useEffect(() => {
    const L = leafletRef.current;
    const map = mapRef.current;
    const group = groupRef.current;
    if (!ready || !L || !map || !group) return;
    group.clearLayers();
    mosques.forEach((m) => {
      const selected = m.id === selectedId;
      L.circle([m.lat, m.lng], { radius: m.radius, color: m.test ? "#f4bb70" : "#95521e", weight: 1, fillOpacity: 0.12 }).addTo(group);
      L.marker([m.lat, m.lng], { icon: pinIcon(L, m.test ? "#95521e" : selected ? "#1d5d46" : "#15242f", selected ? 44 : 34), title: m.name })
        .bindTooltip(textLabel(m.name + (m.test ? " · وضع تجريبي" : "")), { direction: "top", offset: [0, -30] })
        .on("click", () => onSelectRef.current?.(m.id))
        .addTo(group);
    });
    if (mosques.length > 0) {
      const sel = mosques.find((m) => m.id === selectedId);
      if (sel) map.flyTo([sel.lat, sel.lng], 15, { duration: 0.8 });
      else map.fitBounds(group.getBounds().pad(0.3), { maxZoom: 14 });
    }
  }, [mosques, selectedId, ready]);

  return (
    <div className="relative overflow-hidden rounded-[18px] border border-[var(--border)]" style={{ height }}>
      <div ref={host} className="h-full w-full" aria-label="خريطة المساجد" />
      {!ready && <div className="fajr-skeleton absolute inset-0" />}
    </div>
  );
}
