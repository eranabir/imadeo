import { describe, expect, it, vi } from 'vitest';
import { SubjectKind } from '../../db';
import { decideHumanCluster, FaceClusteringService, suggestedIdentity } from './face-clustering.service';

const config = {
  get: vi.fn((key: string) => {
    if (key === 'machineLearning.faceClusterDistance') return 0.45;
    if (key === 'machineLearning.faceClusterRelaxedDistance') return 0.55;
    if (key === 'machineLearning.petClusterDistance') return 0.12;
    if (key === 'machineLearning.faceMinCount') return 3;
    throw new Error(`Unexpected config key ${key}`);
  }),
};

const neighbour = (
  faceId: string,
  distance: number,
  personId: string | null = null,
  assetId = faceId,
) => ({ faceId, personId, assetId, distance });

describe('decideHumanCluster', () => {
  it('uses repeated appearances to accept the same person at the relaxed distance', () => {
    const decision = decideHumanCluster(
      [
        neighbour('current', 0),
        neighbour('front', 0.47, 'same-person'),
        neighbour('older-angle', 0.49, 'same-person'),
        neighbour('different-light', 0.51, 'same-person'),
      ],
      0.45,
      0.55,
      3,
    );

    expect(decision).toMatchObject({ personId: 'same-person', distance: 0.47, isCore: false });
  });

  it('establishes a new identity only from a dense group', () => {
    const dense = decideHumanCluster(
      [neighbour('one', 0), neighbour('two', 0.4), neighbour('three', 0.44)],
      0.45,
      0.55,
      3,
    );
    const isolated = decideHumanCluster(
      [neighbour('one', 0), neighbour('two', 0.4)],
      0.45,
      0.55,
      3,
    );

    expect(dense).toMatchObject({ personId: null, isCore: true });
    expect(dense.unassignedFaceIds).toEqual(['one', 'two', 'three']);
    expect(isolated).toMatchObject({ personId: null, isCore: false });
  });

  it('lets an isolated face join only through an exceptionally close match', () => {
    const veryClose = decideHumanCluster(
      [neighbour('current', 0), neighbour('known', 0.3, 'known-person')],
      0.45,
      0.55,
      3,
    );
    const unsupported = decideHumanCluster(
      [neighbour('current', 0), neighbour('known', 0.4, 'known-person')],
      0.45,
      0.55,
      3,
    );

    expect(veryClose.personId).toBe('known-person');
    expect(unsupported.personId).toBeNull();
  });

  it('does not guess between two equally plausible existing people', () => {
    const decision = decideHumanCluster(
      [
        neighbour('current', 0),
        neighbour('first', 0.3, 'first-person'),
        neighbour('second', 0.32, 'second-person'),
      ],
      0.45,
      0.55,
      3,
    );

    expect(decision).toMatchObject({ personId: null, isCore: false, ambiguous: true });
  });

  it('does not bulk-merge a relaxed cloud of unassigned faces', () => {
    const decision = decideHumanCluster(
      [neighbour('current', 0), neighbour('nearby-one', 0.5), neighbour('nearby-two', 0.52)],
      0.45,
      0.55,
      3,
    );

    expect(decision).toMatchObject({ personId: null, isCore: false });
    expect(decision.unassignedFaceIds).toEqual(['current']);
  });
});

describe('suggestions for older groups', () => {
  const sample = (assetId: string) => ({
    assetId, embedding: '[0,1]', kind: SubjectKind.PERSON, species: null,
  });
  const matches = (id: string) => [
    neighbour('one', 0.31, id), neighbour('two', 0.33, id),
  ];

  it('requires independent examples and rejects close rivals', () => {
    expect(suggestedIdentity(matches('a'), 0.45)).toBe('a');
    expect(suggestedIdentity(matches('a'), 0.12)).toBeNull();
    expect(suggestedIdentity([...matches('a'), neighbour('three', 0.34, 'b')], 0.45)).toBeNull();
    expect(suggestedIdentity([
      neighbour('one', 0.2, 'a', 'same'), neighbour('two', 0.21, 'a', 'same'),
    ], 0.45)).toBeNull();
  });

  it('suggests an established profile only when the sampled photos agree, without writes', async () => {
    const queryRaw = vi.fn().mockResolvedValueOnce([sample('one'), sample('two'), sample('three')])
      .mockResolvedValue(matches('known'));
    const service = new FaceClusteringService({ $queryRaw: queryRaw } as never, config as never);
    await expect(service.suggestMatch('owner', 'old')).resolves.toEqual({ targetId: 'known' });
    expect(queryRaw).toHaveBeenCalledTimes(4);
    const sql = queryRaw.mock.calls[0][0].join(' ');
    expect(sql).toContain('p."ownerId" =');
    expect(sql).toContain('NOT p."isHidden"');
    expect(sql).toContain('pinned."isPinned"');
    expect(sql).toContain('DISTINCT ON (a.id)');
    const scope = queryRaw.mock.calls[1].find((v: { strings?: string[] }) =>
      v?.strings?.join(' ').includes('FROM people known'));
    expect(scope.values).toContain('one');
    expect(scope.strings.join(' ')).toContain('NOT known."isHidden"');
  });

  it('does not suggest a merge for a mixed or unsupported group', async () => {
    for (const second of [matches('different'), []]) {
      const queryRaw = vi.fn().mockResolvedValueOnce([sample('one'), sample('two')])
        .mockResolvedValueOnce(matches('known')).mockResolvedValueOnce(second);
      const service = new FaceClusteringService({ $queryRaw: queryRaw } as never, config as never);
      await expect(service.suggestMatch('owner', 'old')).resolves.toEqual({ targetId: null });
    }
  });
});

describe('FaceClusteringService', () => {
  it('counts distinct media and excludes explicitly detached faces', async () => {
    const queryRaw = vi.fn().mockResolvedValue([
      neighbour('current', 0),
      neighbour('known', 0.3, 'known-person'),
    ]);
    const service = new FaceClusteringService({ $queryRaw: queryRaw } as never, config as never);

    await expect(service.findPerson('owner', [1], SubjectKind.PERSON)).resolves.toEqual({
      personId: 'known-person',
      distance: 0.3,
    });

    const sql = (queryRaw.mock.calls[0][0] as TemplateStringsArray).join(' ');
    expect(sql).toContain('DISTINCT ON ("assetId")');
    expect(sql).toContain('(f."personId" IS NOT NULL OR f."isPinned" = false)');
  });

  it('never matches a cat detection into a dog group', async () => {
    const queryRaw = vi.fn().mockResolvedValue([]);
    const service = new FaceClusteringService({ $queryRaw: queryRaw } as never, config as never);

    await expect(
      service.findPerson('owner', [1], SubjectKind.PET, false, 'cat'),
    ).resolves.toBeNull();

    const speciesFilter = queryRaw.mock.calls[0].find(
      (value) =>
        value &&
        typeof value === 'object' &&
        'strings' in value &&
        Array.from((value as { strings: string[] }).strings).join(' ').includes('pet_group'),
    ) as { strings: string[]; values: unknown[] };
    const sql = Array.from(speciesFilter.strings).join(' ');
    expect(sql).toContain('f.species =');
    expect(sql).toContain('pet_group.species =');
    expect(sql).not.toContain('f."personId" IS NULL');
    expect(speciesFilter.values).toEqual(['cat', 'cat']);
  });

  it('creates one person and assigns every unassigned face in a dense group', async () => {
    const embedding = `[${Array.from({ length: 512 }, () => 0).join(',')}]`;
    const prisma = {
      asset: {
        findFirst: vi.fn().mockResolvedValue({ isDeviceOnly: false, visibility: 'TIMELINE' }),
      },
      assetFace: { updateMany: vi.fn().mockResolvedValue({ count: 3 }) },
      person: { create: vi.fn().mockResolvedValue({ id: 'new-person' }) },
      $queryRaw: vi.fn(async (strings: TemplateStringsArray) => {
        const sql = strings.join('');
        if (sql.includes('SELECT id, embedding::text')) {
          return [
            {
              id: 'current',
              embedding,
              kind: SubjectKind.PERSON,
              species: null,
            },
          ];
        }
        return [
          neighbour('current', 0),
          neighbour('same-one', 0.4),
          neighbour('same-two', 0.44),
        ];
      }),
    };
    const service = new FaceClusteringService(prisma as never, config as never);

    await expect(service.assignFacesForAsset('asset-a', 'owner')).resolves.toEqual(['new-person']);
    expect(prisma.person.create).toHaveBeenCalledTimes(1);
    expect(prisma.assetFace.updateMany).toHaveBeenCalledWith({
      where: {
        id: { in: ['current', 'same-one', 'same-two'] },
        personId: null,
        isPinned: false,
      },
      data: { personId: 'new-person' },
    });
  });

  it('rechecks named references before seeding an unnamed group from a batch', async () => {
    const embedding = JSON.stringify(Array(512).fill(0));
    const prisma = {
      asset: { findFirst: vi.fn().mockResolvedValue({ isDeviceOnly: false, visibility: 'TIMELINE' }) },
      person: { create: vi.fn() },
      assetFace: { updateMany: vi.fn() },
      $queryRaw: vi.fn()
        .mockResolvedValueOnce([{ id: 'candidate', embedding, kind: SubjectKind.PERSON }])
        .mockResolvedValueOnce([neighbour('candidate', 0), neighbour('a', 0.3), neighbour('b', 0.31)])
        .mockResolvedValueOnce([neighbour('ref1', 0.3, 'known'), neighbour('ref2', 0.32, 'known')]),
    };
    const service = new FaceClusteringService(prisma as never, config as never);
    await expect(service.assignFacesForAsset('image', 'owner')).resolves.toEqual(['known']);
    expect(prisma.person.create).not.toHaveBeenCalled();
    expect(prisma.assetFace.updateMany).toHaveBeenCalledWith({
      where: { id: { in: ['candidate'] }, personId: null, isPinned: false },
      data: { personId: 'known' },
    });
  });

  it('assigns only the current face when an existing identity wins', async () => {
    const embedding = `[${Array.from({ length: 512 }, () => 0).join(',')}]`;
    const prisma = {
      asset: {
        findFirst: vi.fn().mockResolvedValue({ isDeviceOnly: false, visibility: 'TIMELINE' }),
      },
      assetFace: { updateMany: vi.fn().mockResolvedValue({ count: 1 }) },
      person: { create: vi.fn() },
      $queryRaw: vi.fn(async (strings: TemplateStringsArray) =>
        strings.join('').includes('SELECT id, embedding::text')
          ? [{ id: 'current', embedding, kind: SubjectKind.PERSON, species: null }]
          : [
              neighbour('current', 0),
              neighbour('known-one', 0.38, 'known-person'),
              neighbour('known-two', 0.42, 'known-person'),
              neighbour('unassigned-neighbour', 0.4),
            ],
      ),
    };
    const service = new FaceClusteringService(prisma as never, config as never);

    await expect(service.assignFacesForAsset('asset-a', 'owner')).resolves.toEqual([
      'known-person',
    ]);
    expect(prisma.person.create).not.toHaveBeenCalled();
    expect(prisma.assetFace.updateMany).toHaveBeenCalledWith({
      where: { id: { in: ['current'] }, personId: null, isPinned: false },
      data: { personId: 'known-person' },
    });
  });

  it('leaves an isolated automatic face unassigned', async () => {
    const embedding = `[${Array.from({ length: 512 }, () => 0).join(',')}]`;
    const prisma = {
      asset: {
        findFirst: vi.fn().mockResolvedValue({ isDeviceOnly: false, visibility: 'TIMELINE' }),
      },
      assetFace: { updateMany: vi.fn() },
      person: { create: vi.fn() },
      $queryRaw: vi.fn(async (strings: TemplateStringsArray) =>
        strings.join('').includes('SELECT id, embedding::text')
          ? [{ id: 'current', embedding, kind: SubjectKind.PERSON, species: null }]
          : [neighbour('current', 0)],
      ),
    };
    const service = new FaceClusteringService(prisma as never, config as never);

    await expect(service.assignFacesForAsset('asset-a', 'owner')).resolves.toEqual([]);
    expect(prisma.person.create).not.toHaveBeenCalled();
    expect(prisma.assetFace.updateMany).not.toHaveBeenCalled();
  });

  it('rebuilds automatic assignments inside named groups while preserving an anchor', async () => {
    const executeRaw = vi.fn().mockResolvedValue(1);
    const service = new FaceClusteringService(
      {
        $executeRaw: executeRaw,
        asset: { findMany: vi.fn().mockResolvedValue([]) },
      } as never,
      config as never,
    );

    await service.recluster('owner');

    const anchorSql = (executeRaw.mock.calls[0][0] as TemplateStringsArray).join(' ');
    const detachSql = (executeRaw.mock.calls[1][0] as TemplateStringsArray).join(' ');
    expect(anchorSql).toContain('WITH needs_anchor');
    expect(anchorSql).toContain('p."thumbnailIsCustom" = true');
    expect(anchorSql).toContain('SET "isPinned" = true');
    expect(detachSql).toContain('f."personId" IS NOT NULL');
    expect(detachSql).not.toContain('p.name =');
  });

  it('serialises one owner so concurrent dense groups create one person', async () => {
    let personCreated = false;
    const embedding = `[${Array.from({ length: 512 }, () => 0).join(',')}]`;
    const prisma = {
      asset: {
        findFirst: vi.fn().mockResolvedValue({ isDeviceOnly: false, visibility: 'TIMELINE' }),
      },
      assetFace: { updateMany: vi.fn().mockResolvedValue({ count: 1 }) },
      person: {
        create: vi.fn(async () => {
          await new Promise((resolve) => setTimeout(resolve, 10));
          personCreated = true;
          return { id: 'one-person' };
        }),
      },
      $queryRaw: vi.fn(async (strings: TemplateStringsArray, ...values: unknown[]) => {
        const sql = strings.join('');
        if (sql.includes('SELECT id, embedding::text')) {
          return [
            {
              id: `face-${String(values[0])}`,
              embedding,
              kind: SubjectKind.PERSON,
              species: null,
            },
          ];
        }
        const current = neighbour(`face-${String(values[1])}`, 0);
        return personCreated
          ? [current, neighbour('known', 0.2, 'one-person')]
          : [current, neighbour('same-one', 0.3), neighbour('same-two', 0.4)];
      }),
    };
    const service = new FaceClusteringService(prisma as never, config as never);

    await Promise.all([
      service.assignFacesForAsset('asset-a', 'owner'),
      service.assignFacesForAsset('asset-b', 'owner'),
    ]);

    expect(prisma.person.create).toHaveBeenCalledTimes(1);
    expect(prisma.assetFace.updateMany).toHaveBeenCalledTimes(2);
  });
});
