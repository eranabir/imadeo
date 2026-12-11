import type { Request, Response } from 'express';
import { EventEmitter, once } from 'node:events';
import { createReadStream } from 'node:fs';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { PassThrough, Readable } from 'node:stream';
import { describe, expect, it, vi } from 'vitest';
import type { AuthDto } from '../../common/auth.types';
import type { AssetService } from './asset.service';
import { MediaController, mimeFor, pipeMediaStream, thumbnailCacheControl } from './media.controller';

it('streams selected originals in a downloadable ZIP', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'imadeo-archive-'));
  try {
    const path = join(directory, 'original');
    const original = Buffer.from('original image bytes');
    await writeFile(path, original);
    const resolveMediaPath = vi.fn().mockResolvedValue({
      path,
      asset: { originalFileName: 'photo.jpg' },
    });
    const controller = new MediaController({ resolveMediaPath } as unknown as AssetService);
    const stream = new PassThrough();
    const attachment = vi.fn();
    const response = Object.assign(stream, { attachment }) as unknown as Response;
    const chunks: Buffer[] = [];
    stream.on('data', (chunk: Buffer) => chunks.push(chunk));
    const finished = once(stream, 'finish');
    const auth = {} as AuthDto;

    await controller.archiveSelection(auth, 'first,second', 'My album', response);
    await finished;

    expect(attachment).toHaveBeenCalledWith('My album.zip');
    expect(resolveMediaPath.mock.calls).toEqual([
      [auth, 'first', 'original'],
      [auth, 'second', 'original'],
    ]);
    const archive = Buffer.concat(chunks);
    expect(archive.readUInt32LE(0)).toBe(0x04034b50);
    expect(archive.includes(original)).toBe(true);
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});

describe('mimeFor', () => {
  it('uses the uploaded filename when a stored original has no extension', () => {
    expect(mimeFor('/data/users/id/library/asset', 'IMG_1234.MOV')).toBe('video/quicktime');
  });

  it('does not treat dots in an extensionless stored filename as its media type', () => {
    expect(
      mimeFor('/data/users/id/library/2019-05-10 22.06.59', '2019-05-10 22.06.59.mov'),
    ).toBe('video/quicktime');
  });

  it('prefers the generated derivative extension', () => {
    expect(mimeFor('/data/users/id/encoded-video/asset.mp4', 'IMG_1234.MOV')).toBe('video/mp4');
  });

  it('serves extensionless DNG originals with their RAW image type', () => {
    expect(mimeFor('/data/users/id/library/asset', 'IMG_1234.dng')).toBe('image/x-adobe-dng');
    expect(mimeFor('/data/users/id/library/asset', 'IMG_1234.DNG')).toBe('image/x-adobe-dng');
  });
});

describe('thumbnailCacheControl', () => {
  it('keeps a finished requested derivative in the private browser cache', () => {
    expect(thumbnailCacheControl('/data/thumbs/photo-thumb.webp', '/data/thumbs/photo-thumb.webp'))
      .toBe('private, max-age=86400');
  });

  it('does not cache provisional browser thumbnails', () => {
    expect(thumbnailCacheControl('/data/thumbs/photo-browser.jpg', '/data/thumbs/photo-browser.jpg'))
      .toBe('private, no-store');
  });

  it('does not cache a lower-resolution fallback under a preview URL', () => {
    expect(thumbnailCacheControl('/data/thumbs/photo-thumb.webp', '/data/thumbs/photo-preview.webp'))
      .toBe('private, no-store');
  });
});

describe('pipeMediaStream', () => {
  it('finishes and closes a normal media stream', async () => {
    const request = new EventEmitter() as Request;
    const responseStream = new PassThrough();
    responseStream.resume();
    const response = responseStream as unknown as Response;
    const source = Readable.from(Buffer.from('thumbnail'));

    await pipeMediaStream(source, request, response);

    expect(source.destroyed).toBe(true);
    expect(response.writableFinished).toBe(true);
  });

  it('destroys the source when the client abandons the response', async () => {
    const request = new EventEmitter() as Request;
    const responseStream = new PassThrough();
    responseStream.resume();
    const response = responseStream as unknown as Response;
    const source = new PassThrough();
    const streaming = pipeMediaStream(source, request, response);
    source.write(Buffer.alloc(64));

    request.emit('aborted');
    await streaming;

    expect(source.destroyed).toBe(true);
  });

  it('closes every file handle across repeated abandoned thumbnail requests', async () => {
    const directory = await mkdtemp(join(tmpdir(), 'imadeo-stream-'));
    const path = join(directory, 'thumbnail.webp');
    await writeFile(path, Buffer.alloc(64 * 1024));

    try {
      for (let index = 0; index < 100; index++) {
        const request = new EventEmitter() as Request;
        const responseStream = new PassThrough();
        responseStream.resume();
        const response = responseStream as unknown as Response;
        const source = createReadStream(path, { highWaterMark: 1 });
        const opened = once(source, 'open');
        const streaming = pipeMediaStream(source, request, response);
        await opened;

        request.emit('aborted');
        await streaming;
        expect(source.closed).toBe(true);
      }
    } finally {
      await rm(directory, { recursive: true, force: true });
    }
  });
});
