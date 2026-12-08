"""Synthetic receipt shape tests: fabricated hashes are not corpus evidence."""
import copy
import unittest
from check_runs import check, METADATA, REQUIRED_GUARDS

class ReceiptFormatTests(unittest.TestCase):
    def setUp(self):
        self.policy_id = "1"*64
        self.manifest_id = "2"*64
        self.manifest = {"purpose":"product_evaluation","policy_sha256":self.policy_id,"samples":[
            {"sample_id":f"synthetic-format-{i}","split":"holdout","original":{"sha256":f"{i:064x}"}}
            for i in range(60)]}
        self.config = {"guards":REQUIRED_GUARDS.copy()}
        def receipt(role, revision):
            r={key:"format-only" for key in METADATA}
            r.update(role=role,manifest_file_sha256=self.manifest_id,safety_policy_sha256=self.policy_id,
                model_configuration_sha256=revision,prediction_file_sha256="3"*64,
                prediction_committed_before_label_access=True,
                outcomes=[{"sample_id":x["sample_id"],"original_sha256":x["original"]["sha256"],
                           "status":"abstained","original_modified":False,"manual_attribute_overwritten":False,
                           "automatic_pair_applied":False,"external_upload":False,"silent_fallback":False,
                           "fallback_used":False} for x in self.manifest["samples"]])
            return r
        self.runs=[receipt("baseline","4"*64),receipt("candidate","5"*64)]
    def test_equal_config_keeps_all_abstentions(self):
        result=check(self.manifest,self.config,self.policy_id,self.runs,self.manifest_id)
        self.assertEqual(result["receipt_coverage"]["candidate"]["abstained"],60)
    def test_missing_a_case_or_an_unsafe_pair_rejects(self):
        for mutation,patt in [(lambda r:r["outcomes"].pop(),"omitted"),
          (lambda r:r["outcomes"][0].update(automatic_pair_applied=True),"automatic_pair")]:
            altered=copy.deepcopy(self.runs)
            mutation(altered[1])
            with self.assertRaisesRegex(ValueError,patt):
                check(self.manifest,self.config,self.policy_id,altered,self.manifest_id)
    def test_policy_mismatch_rejects(self):
        self.runs[1]["abstention_policy_id"]="secret_looser_threshold"
        with self.assertRaisesRegex(ValueError,"configuration differs"):
            check(self.manifest,self.config,self.policy_id,self.runs,self.manifest_id)

if __name__=="__main__":
    unittest.main()
