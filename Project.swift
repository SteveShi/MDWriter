import ProjectDescription

let project = Project(
    name: "MDWriter",
    packages: [
        .package(url: "https://github.com/SteveShi/MDEditorKit.git", from: "2.4.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.4"),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", from: "0.12.1"),
        // Strictly scoped to the out-of-process MDWriterInferenceService.xpc target (never linked into MDWriter.app)
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", from: "3.33.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.1.0")
    ],
    settings: .settings(
        base: [
            "DEVELOPMENT_TEAM": "37YXT4PNH7",
            "SWIFT_VERSION": "6.0",
            "ARCHS": "arm64",
            "CODE_SIGN_STYLE": "Automatic",
            "SWIFT_STRICT_CONCURRENCY": "complete",
            "GENERATE_INFOPLIST_FILE": "YES",
            "COMBINE_HIDPI_IMAGES": "YES",
            "ENABLE_HARDENED_RUNTIME": "YES",
            "DEAD_CODE_STRIPPING": "YES",
            "SWIFT_COMPILATION_MODE": "wholemodule",
            "INFOPLIST_KEY_NSHumanReadableCopyright": "2025 Steve Shi. All Rights Reserved.",
            "INFOPLIST_KEY_LSApplicationCategoryType": "public.app-category.productivity",
            "INFOPLIST_KEY_NSPrincipalClass": "NSApplication"
        ]
    ),
    targets: [
        .target(
            name: "MDWriter",
            destinations: .macOS,
            product: .app,
            bundleId: "listentotherain.MDWriter",
            deploymentTargets: .macOS("14.0"),
            sources: [
                "MDWriter/**",
                "MDWriterInferenceShared/**"
            ],
            resources: [
                "MDWriter/Assets.xcassets",
                "MDWriter/Resources/**"
            ],
            dependencies: [
                .package(product: "MDEditorKit"),
                .package(product: "Sparkle"),
                .package(product: "MCP"),
                .target(name: "MDWriterInferenceService"),
                .sdk(name: "AppIntents", type: .framework),
                .sdk(name: "CoreSpotlight", type: .framework)
            ],
            settings: .settings(
                base: [
                    "GENERATE_INFOPLIST_FILE": "YES",
                    "INFOPLIST_FILE": "MDWriter/App/Info.plist",
                    "PRODUCT_BUNDLE_IDENTIFIER": "listentotherain.MDWriter",
                    "COMBINE_HIDPI_IMAGES": "YES",
                    "ENABLE_HARDENED_RUNTIME": "YES",
                    "OTHER_LDFLAGS": ["-framework", "Sparkle"],
                    "CODE_SIGN_ENTITLEMENTS": "MDWriter/App/MDWriter.entitlements",
                    "MARKETING_VERSION": "4.5.0",
                    "CURRENT_PROJECT_VERSION": "450"
                ]
            )
        ),
        .target(
            name: "MDWriterInferenceService",
            destinations: .macOS,
            product: .xpc,
            bundleId: "listentotherain.MDWriter.InferenceService",
            deploymentTargets: .macOS("14.0"),
            infoPlist: .file(path: "MDWriterInferenceService/Info.plist"),
            sources: [
                "MDWriterInferenceService/**",
                "MDWriterInferenceShared/**"
            ],
            dependencies: [
                .package(product: "MLXLLM"),
                .package(product: "MLXLMCommon"),
                .package(product: "Tokenizers")
            ],
            settings: .settings(
                base: [
                    "GENERATE_INFOPLIST_FILE": "NO",
                    "PRODUCT_BUNDLE_IDENTIFIER": "listentotherain.MDWriter.InferenceService",
                    "ENABLE_HARDENED_RUNTIME": "YES",
                    "CODE_SIGN_ENTITLEMENTS": "MDWriterInferenceService/MDWriterInferenceService.entitlements",
                    "MARKETING_VERSION": "4.5.0",
                    "CURRENT_PROJECT_VERSION": "450"
                ]
            )
        )
    ]
)
