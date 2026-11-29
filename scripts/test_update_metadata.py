import unittest

import build


class UpdateMetadataTests(unittest.TestCase):
    def test_default_tag_matches_unprefixed_published_releases(self):
        self.assertEqual(build.release_download_url("0.6.5", "zBox.zip"),
                         "https://gitee.com/zhidapro/zbox-mac/releases/download/0.6.5/zBox.zip")

    def test_explicit_tag_preserves_prefix(self):
        for tag in ["0.6.5", "v0.6.5"]:
            self.assertIn(f"/download/{tag}/", build.release_download_url("0.6.5", "zBox.zip", tag))

    def test_wrong_version_or_path_is_rejected(self):
        for tag in ["0.6.4", "v0.6.4", "latest", "../0.6.5", "0.6.5/other"]:
            with self.assertRaises(ValueError):
                build.release_download_url("0.6.5", "zBox.zip", tag)


if __name__ == "__main__":
    unittest.main()
