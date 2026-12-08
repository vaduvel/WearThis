"""Contract tests with artificial rank objects: no garment/evaluation evidence."""
import unittest
from calibrate_marqo_acceptance import accept, choose, counts, disjoint, samples


class CalibrationContracts(unittest.TestCase):
    def test_no_threshold_without_support(self):
        rows=[([("a",0.9),("b",0.2)],"a",True)]*29
        self.assertIsNone(choose(rows))
        self.assertFalse(accept(rows[0][0],None))

    def test_rejects_high_wrong_examples(self):
        rows=([([("a",0.9),("b",0.2)],"a",True)]*40+
              [([("a",0.75),("b",0.697)],"b",True)]*20)
        gate=choose(rows)
        self.assertIsNotNone(gate)
        self.assertEqual(counts(rows,gate)["acceptedCorrect"],40)
        self.assertEqual(counts(rows,gate)["acceptedWrong"],0)
        self.assertEqual(counts(rows,gate)["abstained"],20)

    def test_subtype_requires_accepted_and_correct_scope(self):
        labels={"x":{"category":"true","subtype":"shared"}}
        out={"x":([("wrong",0.9),("true",0.75)],{"wrong":[("shared",0.8),("second",0.5)],"true":[]})}
        _,rows=samples(labels,out,{"minimumCosine":0.8,"minimumMargin":0.1})
        gate={"minimumCosine":0.7,"minimumMargin":0.1}
        self.assertEqual(counts(rows,gate)["acceptedWrong"],1)
        _,rows=samples(labels,out,None)
        self.assertEqual(counts(rows,gate)["abstained"],1)

    def test_session_overlap_rejected(self):
        a={"c":{"id":"c","imageSHA256":"one","garmentGroup":"g1","sessionGroup":"same"}}
        b={"h":{"id":"h","imageSHA256":"two","garmentGroup":"g2","sessionGroup":"same"}}
        with self.assertRaisesRegex(ValueError,"sessionGroup"):
            disjoint(a,b)

if __name__=="__main__":
    unittest.main()
