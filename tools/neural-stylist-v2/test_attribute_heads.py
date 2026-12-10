import hashlib
import json
import tempfile
import unittest
from pathlib import Path

import numpy as np
from train_attribute_heads import CONTRACT, load_rows, train


class AttributeHeadsTests(unittest.TestCase):
    allowed = {'neckline': {'round', 'v_neck'}}

    def row(self, i, split='train', group=None, label='round'):
        vector = [0.0] * 768
        vector[0 if label == 'round' else 1] = 1.0
        return {'garment_id': str(i), 'source_group': group or str(i),
                'photo_sha256': hashlib.sha256(str(i).encode()).hexdigest(),
                'split': split, 'image_origin': 'real_photo',
                'encoder_contract': CONTRACT, 'embedding': vector,
                'attributes': {'neckline': {'value': label, 'source': 'user_confirmed'}}}

    def load(self, rows):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'fixture.jsonl'
            path.write_text('\n'.join(json.dumps(r) for r in rows))
            return load_rows([path], self.allowed)

    def test_candidate_and_independent_test_report(self):
        rows = [self.row(i, split, label=label)
                for i, (split, label) in enumerate(
                    [(s, l) for s, n in [('train', 12), ('validation', 8), ('test', 3)]
                     for l in ['round', 'v_neck'] for _ in range(n)])]
        heads, report = train(self.load(rows), self.allowed)
        self.assertEqual(len(heads), 1)
        self.assertEqual(report['neckline']['test'], {'total': 6, 'accepted': 6, 'correct': 6})

    def test_missing_validation_abstains(self):
        rows = [self.row(i, label='round' if i < 12 else 'v_neck') for i in range(24)]
        heads, report = train(self.load(rows), self.allowed)
        self.assertEqual(heads, [])
        self.assertEqual(report['neckline']['status'], 'insufficient_real_validation')

    def test_source_leakage_rejected(self):
        with self.assertRaisesRegex(ValueError, 'Source groups'):
            self.load([self.row(1, group='a'), self.row(2, 'validation', group='a')])

    def test_synthetic_validation_rejected(self):
        row = self.row(1, 'validation')
        row['image_origin'] = 'synthetic'
        with self.assertRaisesRegex(ValueError, 'real photos'):
            self.load([row])

    def test_wrong_encoder_and_duplicate_photo_rejected(self):
        row = self.row(1)
        row['encoder_contract'] = 'other'
        with self.assertRaisesRegex(ValueError, 'encoder contract'):
            self.load([row])
        first, second = self.row(1), self.row(2)
        second['photo_sha256'] = first['photo_sha256']
        with self.assertRaisesRegex(ValueError, 'Repeated garment or image'):
            self.load([first, second])

    def test_nonunit_embedding_rejected(self):
        row = self.row(1)
        row['embedding'] = np.zeros(768).tolist()
        with self.assertRaisesRegex(ValueError, 'embedding'):
            self.load([row])


if __name__ == '__main__':
    unittest.main()
