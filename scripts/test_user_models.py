import copy
import unittest

from package_plugin import validate_web


class UserModelManifestTests(unittest.TestCase):
    def test_optional_user_models_require_capabilities_and_host_support(self):
        manifest = {"runtime": "web", "minimumHostVersion": "0.9.0",
                    "capabilities": ["network.request", "settings.read"],
                    "web": {"userConfiguredModels": True}}
        validate_web(manifest)
        for field, value in [("minimumHostVersion", "0.8.6"),
                             ("capabilities", ["network.request"]),
                             ("web", {"userConfiguredModels": "true"}),
                             ("web", {"userConfiguredModels": False})]:
            invalid = copy.deepcopy(manifest)
            invalid[field] = value
            with self.subTest(field=field, value=value), self.assertRaises(ValueError):
                validate_web(invalid)

    def test_legacy_static_endpoints_still_validate(self):
        validate_web({"runtime": "web", "minimumHostVersion": "0.8.0",
                      "capabilities": ["network.request"],
                      "web": {"requestEndpoints": [{"id": "sample", "method": "GET", "url": "https://example.com/data"}]}})


if __name__ == "__main__":
    unittest.main()
