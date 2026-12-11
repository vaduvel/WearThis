"""Render blinded, local-only outfit plates from the existing photos."""
import argparse
import json
from pathlib import Path
import random
import textwrap

from PIL import Image, ImageDraw, ImageFont, ImageOps


def records(path):
    with path.open() as stream:
        return [json.loads(line) for line in stream]


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    for key in ('probe', 'results', 'reference', 'output', 'key', 'font'):
        cli.add_argument(f'--{key}', required=True, type=Path)
    args = cli.parse_args()
    args.output.mkdir(mode=0o700, exist_ok=False)
    photos = {row['id']: args.probe / 'photos' / row['photo'] for row in records(args.probe / 'photos.private.jsonl')}
    briefs = json.loads((args.probe / 'briefs.json').read_text())
    rows = {(row['scenario'], row['arm']): row for row in records(args.results)}
    ref = {row['id']: row['items'] for row in records(args.reference) if row.get('valid_structure', row['valid_identity'])}
    title = ImageFont.truetype(str(args.font), 29)
    regular = ImageFont.truetype(str(args.font), 20)
    small = ImageFont.truetype(str(args.font), 15)
    key = {}
    for index, (scene, brief) in enumerate(briefs.items(), 1):
        options = {}
        for arm in ('g06_context', 'unified'):
            row = rows[scene, arm]
            shown = row['selected']
            options[f'{arm}:final'] = shown[0] if shown else []
            viable = [candidate for candidate in row['candidates'] if candidate['severity'] == 0
                      and (not shown or set(candidate['items']) != set(shown[0]))]
            if viable:
                # Probe an alternative with a pre-existing, independent base
                # heuristic. This exports a sample, not the oracle of the pool.
                field = 'baseline' if arm == 'g06_context' else 'native_score'
                options[f'{arm}:pool'] = max(viable, key=lambda candidate: candidate[field])['items']
        if scene in ref:
            options['reference'] = ref[scene]
        if scene == 'adjust':
            study = json.loads((args.probe / 'study.json').read_text())
            aliases = {record['garment']['id']: record['id'] for record in study['wardrobe']}
            previous = next(entry['previous'] for entry in study['scenarios'] if entry['id'] == scene)
            options['original'] = [aliases[uid] for uid in previous]
        labels = list(options)
        random.Random(6811 + index).shuffle(labels)
        code = f'U{index:02d}'
        key[code] = {'scenario': scene, 'labels': {chr(65 + n): arm for n, arm in enumerate(labels)}}
        lines = textwrap.wrap(brief, 94)
        panel = Image.new('RGB', (1080, 115 + len(labels) * 157), '#f5f0e9')
        canvas = ImageDraw.Draw(panel)
        canvas.text((26, 13), f'WearThis  /  {code}', fill='#611e31', font=title)
        for n, line in enumerate(lines):
            canvas.text((26, 54 + n * 24), line, fill='#332b29', font=regular)
        for n, arm in enumerate(labels):
            y = 110 + n * 157
            canvas.rounded_rectangle((24, y, 1056, y + 145), radius=12, fill='#fffdf8')
            canvas.text((41, y + 14), chr(65 + n), fill='#611e31', font=title)
            items = options[arm]
            if not items:
                canvas.text((100, y + 45), 'Nicio variantă disponibilă', fill='#332b29', font=regular)
            for i, alias in enumerate(items):
                x = 96 + i * min(180, 945 // len(items))
                with Image.open(photos[alias]) as raw:
                    photo = ImageOps.contain(raw.convert('RGB'), (146, 117))
                panel.paste(photo, (x + (146 - photo.width) // 2, y + 5))
                canvas.text((x + 56, y + 125), alias, fill='#4a3733', font=small)
        panel.save(args.output / f'{code}.jpg', quality=92)
    (args.output / 'INDEX.md').write_text('# WearThis Unified · evaluare oarbă\n\n' + '\n'.join(
        f'- [{code}]({code}.jpg) — {briefs[row["scenario"]]}' for code, row in key.items()) + '\n')
    args.key.write_text(json.dumps(key, indent=2))


if __name__ == '__main__':
    main()
