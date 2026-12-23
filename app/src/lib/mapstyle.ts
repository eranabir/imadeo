import type { StyleSpecification } from 'maplibre-gl';

/** The same keyless vector styles as the mobile app. TileJSON supplies attribution. */
export function mapStyle(dark: boolean): string | StyleSpecification {
  const override = import.meta.env.VITE_MAP_TILES;
  if (!override) return `https://tiles.openfreemap.org/styles/${dark ? 'dark' : 'positron'}`;

  // Self-hosted deployments can still provide a raster XYZ template.
  const ratio = typeof window !== 'undefined' && window.devicePixelRatio > 1.5 ? '@2x' : '';
  return {
    version: 8,
    sources: {
      base: {
        type: 'raster',
        tiles: [override.replace('{ratio}', ratio)],
        tileSize: 256,
        attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors',
      },
    },
    layers: [{ id: 'base', type: 'raster', source: 'base' }],
  };
}

/**
 * A camera that frames whatever points there are.
 *
 * A map opening on a fixed coordinate shows an ocean and invites you to go and
 * find your own holiday. Shared with the mobile client so both open the same
 * way.
 */
export function frameOf(points: { latitude: number; longitude: number }[]) {
  if (points.length === 0) return null;

  const lat = points.map((p) => p.latitude);
  const lng = points.map((p) => p.longitude);
  const span = Math.max(Math.max(...lat) - Math.min(...lat), Math.max(...lng) - Math.min(...lng));

  return {
    bounds: [
      [Math.min(...lng), Math.min(...lat)],
      [Math.max(...lng), Math.max(...lat)],
    ] as [[number, number], [number, number]],
    centre: [
      (Math.max(...lng) + Math.min(...lng)) / 2,
      (Math.max(...lat) + Math.min(...lat)) / 2,
    ] as [number, number],
    // Approximate on purpose: it only has to open somewhere sensible, and the
    // map is draggable the moment it appears.
    zoom: span > 40 ? 1.5 : span > 10 ? 3.5 : span > 2 ? 6.5 : span > 0.2 ? 9.5 : 12,
  };
}
