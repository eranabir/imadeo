/// <reference types="vite/client" />

interface ImportMetaEnv {
  /** Optional raster XYZ template. External hosts also need to be allowed in nginx.conf. */
  readonly VITE_MAP_TILES?: string;
}

interface ImportMeta {
  readonly env: ImportMetaEnv;
}
