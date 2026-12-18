# Credits

CueJet is original software released under the MIT license. Its design was informed by [Freefall](https://github.com/walidboulanouar/freefall), [Opensky](https://github.com/saadkamal/opensky) and [Benson](https://github.com/kenveroworks/benson). No source files or assets from those apps are incorporated.

* [FluidAudio 0.18.7](https://github.com/FluidInference/FluidAudio/tree/a4a2679591e9c9c2fa73c417f60c5cdc1930bdfb) provides local speech inference under Apache 2.0. The build includes its license.
* Downloadable [NVIDIA Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) parameters are licensed separately under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The [Core ML conversion](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) comes from FluidInference. CueJet does not redistribute the model or change its weights.
* Optional [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra) by Moondream is derived from NVIDIA Parakeet v3. [FluidInference’s Core ML conversion](https://huggingface.co/FluidInference/parakeet-ultra-coreml) is available under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). CueJet downloads the conversion unchanged on request. It does not ship the weights.
* CleverLang 0.2.1 compiled the original decision rules into the included C files. The compiler is licensed under Apache 2.0 with LLVM exceptions.
* macOS system frameworks, SF Symbols, Apple speech and Apple Intelligence are supplied by Apple. Optional language features depend on local availability. The open-source license applies to CueJet.
