import unittest
from release_plan import release_plan


class ReleasePlanTests(unittest.TestCase):
    def test_new_version_publishes(self):
        self.assertEqual(release_plan("3.14", "v3.13", "3.13"), "publish")
        self.assertEqual(release_plan("3.10", "v3.9", "3.9"), "publish")
        self.assertEqual(release_plan("4.0", "v3.99", "3.99"), "publish")

    def test_existing_and_older_versions_skip(self):
        for version in ("3.13", "3.13.0", "3.12"):
            self.assertEqual(release_plan(version, "v3.13", "3.13"), "skip")

    def test_failed_feed_update_can_be_recovered(self):
        self.assertEqual(release_plan("3.13", "v3.13", "3.12"), "refresh")
        self.assertEqual(release_plan("3.13", "v3.13", "3.13", manual=True), "refresh")

    def test_invalid_state_fails_closed(self):
        with self.assertRaises(ValueError):
            release_plan("3.14", "v3.13", "3.15")
        with self.assertRaises(ValueError):
            release_plan("latest", "v3.13", "3.13")
        with self.assertRaises(ValueError):
            release_plan("3.14", "3.13", "3.13")


if __name__ == "__main__":
    unittest.main()
