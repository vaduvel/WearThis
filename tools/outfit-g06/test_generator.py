"""Regression cases built independently of the exam wardrobe."""
import hashlib
import unittest

from generator import Item, Search


def piece(alias, role, subtype, color, warmth, **extra):
    name = extra.pop("name", f"{subtype} {color}")
    return Item(alias, hashlib.sha256(name.encode()).hexdigest(),
                {"name": name, "role": role, "subtype": subtype, "color": color,
                 "warmth": warmth, "formality": .55, "styles": ["classic"]} | extra)


class GeneratorTest(unittest.TestCase):
    def setUp(self):
        self.items = {item.alias: item for item in (
            piece("a", "top", "tee", "white", 0),
            piece("b", "top", "sweater", "blue", 2),
            piece("c", "bottom", "jeans", "navy", 1),
            piece("d", "bottom", "straightSkirt", "black", 0, length="short"),
            piece("e", "footwear", "ankleBoots", "brown", 0, rain=True),
            piece("f", "footwear", "balletFlats", "red", 0, foot_coverage=False),
            piece("g", "outerwear", "rainShell", "green", 1, rain=True),
            piece("h", "outerwear", "coat", "brown", 3),
            piece("i", "midLayer", "sweater", "green", 2),
            piece("j", "midLayer", "cardigan", "beige", 1),
        )}

    def search(self, temperature, rain=False, exposure="outdoor", locks=(), layering=False, mid=False, items=None):
        items = self.items if items is None else items
        return Search(items, {"context": {"conditions": {"exposure": exposure, "rain": rain}},
                              "layering": layering, "requiresMidLayer": mid},
                      {"eligible": list(reversed(items)), "temperature": temperature}, locks)

    def test_rain_preserves_uncertainty_and_prioritizes_verified_protection(self):
        search = self.search(13, rain=True, locks=("a", "c"))
        base = (("a", "top"), ("c", "bottom"))
        verified = search.weather(base + (("e", "footwear"), ("g", "outerwear")), True)
        inferred = search.weather(base + (("e", "footwear"), ("h", "outerwear")), True)
        open_foot = search.weather(base + (("f", "footwear"), ("g", "outerwear")), True)
        self.assertEqual(0, verified[0])
        self.assertNotIn("rain_outer_unverified", verified[3])
        self.assertIn("rain_outer_unverified", inferred[3])
        self.assertGreater(inferred[1], verified[1])
        self.assertGreater(open_foot[0], verified[0])
        options, _ = search.generate()
        self.assertTrue(any(("f", "footwear") in row for row in options))

    def test_temperature_and_exposure_affect_preferences(self):
        cool = (("a", "top"), ("c", "bottom"), ("e", "footwear"))
        warm = (("b", "top"), ("c", "bottom"), ("e", "footwear"), ("h", "outerwear"))
        cold_search = self.search(3)
        hot_search = self.search(29)
        self.assertLess(cold_search.weather(warm, True)[1], cold_search.weather(cool, True)[1])
        self.assertLess(hot_search.weather(cool, True)[1], hot_search.weather(warm, True)[1])
        indoor = self.search(3, rain=True, exposure="indoor")
        self.assertFalse(any(note.startswith("rain") for note in indoor.weather(cool, True)[3]))
        hot_indoor = self.search(30, exposure="indoor")
        with_coat = cool + (("h", "outerwear"),)
        self.assertGreater(hot_indoor.weather(with_coat, True)[1], hot_indoor.weather(cool, True)[1])
        self.assertIn("high_insulation_estimate", hot_indoor.weather(with_coat, True)[3])

    def test_intermediate_layer_and_required_outer_are_mandatory(self):
        search = self.search(13, locks=("g",), layering=True, mid=True)
        rows, _ = search.generate()
        self.assertTrue(rows)
        self.assertTrue(all(("g", "outerwear") in row and any(role == "midLayer" for _, role in row) for row in rows))

    def test_bulky_knits_remain_eligible_but_have_a_clearance_cost(self):
        search = self.search(3)
        heavy = (("b", "top"), ("i", "midLayer"))
        self.assertGreater(search.layer_risk(heavy), 0)
        self.assertEqual(search.layer_risk((("a", "top"), ("i", "midLayer"))), 0)
        candidates, _ = search.generate()
        self.assertTrue(any(set(heavy) <= set(row) for row in candidates))

    def test_relabeling_and_reversed_order_preserve_search(self):
        renamed = {f"new-{index}": Item(f"new-{index}", item.content_hash, item.data)
                   for index, item in enumerate(reversed(list(self.items.values())))}
        first, second = self.search(12), self.search(12, items=renamed)
        self.assertEqual([first.signature(row) for row in first.generate(4)[0]],
                         [second.signature(row) for row in second.generate(4)[0]])

    def test_history_is_a_soft_cost_and_never_penalizes_a_locked_piece(self):
        no_history = self.search(12, locks=("a",))
        seen = Search(self.items, no_history.request, no_history.context, locks=("a",),
                      history=(("a", "c", "f"), ("a", "c", "f")))
        outfit = (("a", "top"), ("c", "bottom"), ("e", "footwear"))
        native = {"style": .6, "color": .6, "layering": .6, "seasonal_penalty": 0}
        self.assertGreater(seen.evaluate(outfit, native)["history_cost"], 0)
        unused = (("a", "top"), ("d", "bottom"), ("e", "footwear"))
        self.assertEqual(0, seen.evaluate(unused, native)["history_cost"])
        self.assertIn(outfit, seen.generate()[0])

    def test_unavailable_lock_never_falls_through(self):
        search = self.search(12, locks=("absent",))
        self.assertEqual(search.generate()[1]["failure"], "required_item_ineligible")


if __name__ == "__main__":
    unittest.main()
