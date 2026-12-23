import { afterEach, describe, expect, it, vi } from 'vitest';
import { mapStyle } from './mapstyle';

describe('Places map style', () => {
  afterEach(() => {
    vi.unstubAllEnvs();
    vi.unstubAllGlobals();
  });

  it('loads both themes without credentials', () => {
    vi.stubEnv('VITE_MAP_TILES', '');
    expect(mapStyle(false)).toBe('https://tiles.openfreemap.org/styles/positron');
    expect(mapStyle(true)).toBe('https://tiles.openfreemap.org/styles/dark');
  });

  it.each([[1, ''], [2, '@2x']] as const)('keeps custom tiles at pixel ratio %i', (ratio, suffix) => {
    vi.stubEnv('VITE_MAP_TILES', '/tiles/{z}/{x}/{y}{ratio}.png');
    vi.stubGlobal('window', { devicePixelRatio: ratio });
    expect(mapStyle(false)).toMatchObject({
      sources: { base: { type: 'raster', tiles: [`/tiles/{z}/{x}/{y}${suffix}.png`] } },
    });
  });
});
