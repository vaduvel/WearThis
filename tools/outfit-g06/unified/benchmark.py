"""Compare the native Unified engine with the original contextual G06 path."""
import argparse
import json
from pathlib import Path
import subprocess
import sys
import time

import torch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from generator import Item, Search


def records(path):
    with path.open() as stream:
        return [json.loads(line) for line in stream]


def export_embeddings(probe):
    receipts = {row['id']: row['sha256'] for row in records(probe / 'photos.private.jsonl')}
    vectors = {}
    for path in sorted((probe / 'marqo').glob('*.pt')):
        shard = torch.load(path, weights_only=True, map_location='cpu')
        for alias, digest, vector in zip(shard['ids'], shard['sha256'], shard['vectors'], strict=True):
            if receipts.get(alias) != digest or alias in vectors or vector.shape != (768,) or not vector.isfinite().all():
                raise ValueError(f'Invalid image embedding receipt for {alias}')
            vectors[alias] = vector.tolist()
    if vectors.keys() != receipts.keys():
        raise ValueError('Embedding coverage does not match the photo manifest')
    return vectors


def g06(host, study_file, receipts, ceiling):
    study = json.loads(study_file.read_text())
    aliases = {row['garment']['id']: row['id'] for row in study['wardrobe']}
    with subprocess.Popen([str(host), str(study_file)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as process:
        projection = json.loads(process.stdout.readline())
        items = {alias: Item(alias, receipts[alias], row) for alias, row in projection['catalog'].items()}
        for scene in study['scenarios']:
            started = time.monotonic()
            ident = scene['id']
            locks, previous = ([aliases[i] for i in scene[field]] for field in ('required', 'previous'))
            search = Search(items, scene, projection['contexts'][ident], locks, previous)
            # Keep the original beam policy. Choose the widest beam whose
            # generated successor count plus complete reviews fits the ceiling.
            for width in range(28, 0, -1):
                candidates, trace = search.generate(width=width)
                operations = sum(trace.get('expanded', {}).values()) + len(candidates)
                if operations <= ceiling:
                    break
            else:
                raise ValueError(f'Budget cannot fit G06 at beam width 1: {ident}')
            process.stdin.write(json.dumps({'scenario': ident, 'candidates': candidates}) + '\n')
            process.stdin.flush()
            result = json.loads(process.stdout.readline())
            rows = [search.evaluate(candidate, row) for candidate, row in zip(candidates, result['rows'], strict=True)
                    if isinstance(row, dict)]
            ordered = sorted(rows, key=lambda row: (row['protected'], -row['baseline'], search.signature(row['placements'])))
            for row in rows:
                row['severity'] = sum(row['protected'])
            yield {'scenario': ident, 'arm': 'g06_context', 'candidates': rows,
                   'selected': [row['items'] for row in ordered[:5]], 'width': width, 'operations': operations,
                   'trace': trace, 'milliseconds_with_beam_probes': (time.monotonic() - started) * 1000}
        process.stdin.close()
        if process.wait():
            raise RuntimeError('G06 native evaluator failed')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('host', 'probe', 'heads', 'output'):
        parser.add_argument(f'--{name}', required=True, type=Path)
    parser.add_argument('--ceiling', default=2500, type=int)
    args = parser.parse_args()
    args.output.mkdir(mode=0o700, exist_ok=False)
    embeddings = args.output / 'vectors.private.json'
    embeddings.write_text(json.dumps(export_embeddings(args.probe)))
    study = args.probe / 'study.json'
    receipts = {row['id']: row['sha256'] for row in records(args.probe / 'photos.private.jsonl')}
    with (args.output / 'engine.private.jsonl').open('x') as output:
        subprocess.run([args.host, study, args.heads, embeddings, str(args.ceiling)], stdout=output, check=True)
        for row in g06(args.host, study, receipts, args.ceiling):
            output.write(json.dumps(row, ensure_ascii=False) + '\n')


if __name__ == '__main__':
    main()
