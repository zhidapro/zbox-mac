# Dependencies and endpoint provenance

CryptoJS 4.2.0 is vendored from the npm release `crypto-js-4.2.0.tgz` under the MIT license (vendor/LICENSE.crypto-js). Only MD5 and AES-CBC are used, as required by Youdao's public browser wire format; these are not used for protecting personal API keys.

The Youdao adapter was independently implemented from the public website's 1.0.9 bundle, inspected 2026-10-24: https://shared.ydstatic.com/dict/translation-website/1.0.9/js/app.f33312d3.js . Its browser bootstrap value and dynamic response keys are public protocol parameters, not account credentials. Bing parameters come from https://cn.bing.com/translator at request time. Neither website is a promised stable third-party API. No Easydict code or project credentials are included.

Personal API keys are supplied in host settings and injected by the shared native container, only at the manifest-declared provider endpoint. The page never receives them. Free-model status and quotas can change; there is no paid-model fallback.

Youdao first receives its own anonymous website cookie via the manifest-declared page endpoint. The native container keeps these cookies only in a dedicated ephemeral store for the current light app process, never reads browser cookies, and clears them on close. Authenticated model endpoints cannot join that cookie session.
