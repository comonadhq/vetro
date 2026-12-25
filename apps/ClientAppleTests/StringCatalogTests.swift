import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@Suite("Client String Catalog Compliance")
struct StringCatalogTests {
    static let expectedLanguages = [
        "en-GB",
        "zh-Hans",
        "ja",
        "ko",
        "de",
        "fr",
        "es",
        "pt-BR",
        "it"
    ]

    @Test("Bundle declares en-GB development language and 9 CFBundleLocalizations [control:client-string-catalog]")
    func bundleDeclaresNineLanguagesAndCatalogsPassAudit() throws {
        let devRegion = Bundle.main.object(forInfoDictionaryKey: "CFBundleDevelopmentRegion") as? String
        #expect(devRegion == "en-GB")

        let bundleLocalizations = try #require(
            Bundle.main.object(forInfoDictionaryKey: "CFBundleLocalizations") as? [String]
        )
        #expect(bundleLocalizations == Self.expectedLanguages)

        let repoRoot = repositoryRootURL()
        let localizableURL = repoRoot.appendingPathComponent("apps/ClientApple/Localizable.xcstrings")
        let infoPlistCatalogURL = repoRoot.appendingPathComponent("apps/ClientApple/InfoPlist.xcstrings")
        let infoPlistURL = repoRoot.appendingPathComponent("apps/ClientApple/Info.plist")

        let localizable = try StringCatalogFile.load(from: localizableURL)
        let infoPlistCatalog = try StringCatalogFile.load(from: infoPlistCatalogURL)
        #expect(!localizable.strings.isEmpty)

        let localizableViolations = StringCatalogAudit.audit(
            catalog: localizable,
            requiredLanguages: bundleLocalizations,
            expectedSourceLanguage: "en-GB"
        )
        #expect(localizableViolations.isEmpty, "Localizable.xcstrings violations: \(localizableViolations)")

        let usageDescriptions = try loadUsageDescriptions(from: infoPlistURL)
        #expect(usageDescriptions.keys.contains("NSCameraUsageDescription"))
        #expect(usageDescriptions.keys.contains("NSFaceIDUsageDescription"))
        #expect(usageDescriptions.keys.contains("NSLocalNetworkUsageDescription"))
        #expect(usageDescriptions.keys.contains("NSMicrophoneUsageDescription"))

        let infoPlistViolations = StringCatalogAudit.audit(
            catalog: infoPlistCatalog,
            requiredLanguages: bundleLocalizations,
            expectedSourceLanguage: "en-GB",
            requiredKeys: Array(usageDescriptions.keys).sorted()
        )
        #expect(infoPlistViolations.isEmpty, "InfoPlist.xcstrings violations: \(infoPlistViolations)")

        for (key, plistValue) in usageDescriptions {
            let catalogValue = infoPlistCatalog.strings[key]?.localizations?["en-GB"]?.stringUnit?.value
            #expect(catalogValue == plistValue, "InfoPlist.xcstrings en-GB value for \(key) differs from Info.plist")
        }

        for language in bundleLocalizations {
            let lprojPath = Bundle.main.path(forResource: language, ofType: "lproj")
            #expect(lprojPath != nil, "Missing compiled \(language).lproj in VetroClient bundle")
        }
    }

    @Test(
        "Catalog audit rejects missing language, empty string, self-build text, bad placeholders, and missing plurals"
    )
    func catalogAuditRejectsDefects() throws {
        let catalog = try JSONDecoder().decode(
            StringCatalogFile.self,
            from: Data(StringCatalogTestFixtures.defectiveCatalogJSON.utf8)
        )
        let violations = StringCatalogAudit.audit(
            catalog: catalog,
            requiredLanguages: ["en-GB", "fr", "ja", "de"],
            expectedSourceLanguage: "en-GB",
            requiredKeys: ["NSCameraUsageDescription"]
        )

        #expect(violations.contains(.missingRequiredKey("NSCameraUsageDescription")))
        #expect(violations.contains(.missingLanguage(key: "App Title", language: "de")))
        #expect(violations.contains(.emptyValue(key: "App Title", language: "fr")))
        #expect(
            violations.contains(
                .forbiddenSelfBuildOrWebLink(key: "App Title", language: "ja", token: "VETRO_DISABLE_BILLING")
            )
        )
        #expect(
            violations.contains(
                .forbiddenSelfBuildOrWebLink(key: "External", language: "en-GB", token: "https://")
            )
        )
        #expect(
            violations.contains(
                .forbiddenSelfBuildOrWebLink(key: "External", language: "fr", token: "self-built")
            )
        )
        #expect(hasForbiddenViolation(in: violations, key: "BareLink", language: "de"))
        #expect(hasForbiddenViolation(in: violations, key: "BareLink", language: "fr"))
        #expect(hasForbiddenViolation(in: violations, key: "BareLink", language: "ja"))
        #expect(
            violations.contains(
                .missingPluralForm(key: "Connect to %@ (%lld routes)", language: "fr", form: "one")
            )
        )
        #expect(
            violations.contains(
                .missingPluralForm(key: "Connect to %@ (%lld routes)", language: "de", form: "one")
            )
        )
        #expect(
            violations.contains(
                .missingPluralForm(key: "%lld files", language: "fr", form: "one")
            )
        )
        #expect(
            violations.contains(
                .missingPluralForm(key: "Removed %lld (%@), %lld.", language: "fr", form: "one")
            )
        )
        #expect(
            violations.contains(
                .placeholderMismatch(key: "Connect to %@ (%lld routes)", language: "ja")
            )
        )
    }

    @Test("British English fallback resolves development string for unsupported locale and translates French")
    func britishEnglishFallbackResolvesForUnsupportedLocale() {
        let english = String(
            localized: LocalizedStringResource("End Session", locale: Locale(identifier: "en-GB"), bundle: .main)
        )
        let french = String(
            localized: LocalizedStringResource("End Session", locale: Locale(identifier: "fr"), bundle: .main)
        )
        let fallback = String(
            localized: LocalizedStringResource("End Session", locale: Locale(identifier: "nl"), bundle: .main)
        )
        #expect(english == "End Session")
        #expect(french == "Terminer la session")
        #expect(fallback == english)
    }

    @Test("Plural resources resolve singular and plural forms in British English and French")
    func pluralResourcesResolveInBritishEnglishAndFrench() {
        let enLocale = Locale(identifier: "en-GB")
        let frLocale = Locale(identifier: "fr")

        let enOneMac = String(
            localized: LocalizedStringResource("\(1) Macs", locale: enLocale, bundle: .main)
        )
        let enTwoMacs = String(
            localized: LocalizedStringResource("\(2) Macs", locale: enLocale, bundle: .main)
        )
        let frOneDay = String(
            localized: LocalizedStringResource("Sign-in expires in \(1) days", locale: frLocale, bundle: .main)
        )
        let frThreeDays = String(
            localized: LocalizedStringResource("Sign-in expires in \(3) days", locale: frLocale, bundle: .main)
        )
        let enOneItem = String(
            localized: LocalizedStringResource(
                "Removed \(1) items and freed \("4 MB").",
                locale: enLocale,
                bundle: .main
            )
        )
        let enTwoItems = String(
            localized: LocalizedStringResource(
                "Removed \(2) items and freed \("4 MB").",
                locale: enLocale,
                bundle: .main
            )
        )
        let frTwoSkipped = String(
            localized: LocalizedStringResource(
                "Removed \(1) items (\("4 MB")), skipped \(2).",
                locale: frLocale,
                bundle: .main
            )
        )
        let frOneSkipped = String(
            localized: LocalizedStringResource(
                "Removed \(2) items (\("4 MB")), skipped \(1).",
                locale: frLocale,
                bundle: .main
            )
        )

        #expect(enOneMac == "1 Mac")
        #expect(enTwoMacs == "2 Macs")
        #expect(frOneDay == "La connexion expire dans 1 jour")
        #expect(frThreeDays == "La connexion expire dans 3 jours")
        #expect(enOneItem == "Removed 1 item and freed 4 MB.")
        #expect(enTwoItems == "Removed 2 items and freed 4 MB.")
        #expect(frTwoSkipped == "1 élément supprimé (4 MB), 2 ignorés.")
        #expect(frOneSkipped == "2 éléments supprimés (4 MB), 1 ignoré.")
    }

    @Test("Every unlock notice, gesture guide, and accessibility key exists in Localizable.xcstrings")
    @MainActor
    func coreModelKeysExistInLocalizableCatalog() throws {
        let localizableURL = repositoryRootURL().appendingPathComponent("apps/ClientApple/Localizable.xcstrings")
        let localizable = try StringCatalogFile.load(from: localizableURL)

        var keys: [String] = []
        keys.append(contentsOf: UnlockActionStatus.allCases.map { WorkspaceStore.macUnlockNotice(for: $0).key })
        keys.append(contentsOf: TouchGestureCategory.allCases.map(\.title.key))
        keys.append(
            contentsOf: TouchGestureCatalog.allEntries.flatMap {
                [$0.title.key, $0.gesture.key, $0.detail.key, $0.spokenLabel.key]
            }
        )
        keys.append(contentsOf: [
            ControlRefusal.text.key,
            WorkspaceAccessibilityCopy.trackpadLabel.key,
            WorkspaceAccessibilityCopy.videoSurfaceLabel(hostName: "Studio Mac").key,
            WorkspaceAccessibilityCopy.videoSurfaceValue(hasRenderedFrame: false, isRelativeTrackpadModeActive: false)
                .key,
            WorkspaceAccessibilityCopy.videoSurfaceValue(hasRenderedFrame: true, isRelativeTrackpadModeActive: false)
                .key,
            WorkspaceAccessibilityCopy.videoSurfaceValue(hasRenderedFrame: true, isRelativeTrackpadModeActive: true)
                .key,
            WorkspaceAccessibilityCopy.videoSurfaceHint(
                isInputEnabled: true, isRelativeTrackpadModeActive: false, rules: .content
            ).key,
            WorkspaceAccessibilityCopy.videoSurfaceHint(
                isInputEnabled: true, isRelativeTrackpadModeActive: true, rules: .content
            ).key,
            WorkspaceAccessibilityCopy.trackpadHint(isInputEnabled: true).key,
            WorkspaceAccessibilityCopy.dictationHint(isInputEnabled: true, isActive: false).key,
            WorkspaceAccessibilityCopy.dictationHint(isInputEnabled: true, isActive: true).key,
            MacKeyboardKeyFace(role: .function).spokenName.key,
            MacKeyboardKeyFace(role: .dictation).spokenName.key,
            ClientLegalLinks.sectionTitle.key
        ])
        keys.append(contentsOf: ClientLegalLinks.upgradeSheetLinks.map(\.title.key))
        keys.append(contentsOf: MacTextSize.allCases.map(\.title.key))
        keys.append(contentsOf: VetroFunction.all.flatMap { [$0.title.key, $0.sentence.key] + $0.words.map(\.key) })
        keys.append(contentsOf: KeyFeedback.allCases.map(\.title.key))
        keys.append(contentsOf: [TrackingSpeedCard.doneTitle.key, TrackingSpeedCard.sentence.key])
        keys.append(contentsOf: [DragLockCue.ready, .locked].compactMap(\.spokenValue?.key))
        keys.append(contentsOf: SystemAction.allCases.map { MacKeyboardKeyFace(role: .system($0)).spokenName.key })
        keys.append(
            contentsOf: MacKeyboardView.Layer.allCases
                .flatMap { MacKeyboardView.layout(.block, layer: $0) }
                .flatMap(\.rows).flatMap(\.self)
                .map { MacKeyboardKeyFace(role: $0.role) }
                .filter { $0.systemImage != nil }
                .map(\.spokenName.key)
        )

        let blocks: [FunctionBlock] = [
            .needsSession, .needsNoSession, .needsPlan, .olderMacApp, .macIsAwake, .wakeNotApproved, .noWakeAddress,
            .noGroups,
            .noVetroDisplay, .vetroDisplayNotShown, .oneTextSize, .noBiometry, .macIsUnlocked,
            .onlyOnIPhone,
            .unlockIsOff(.turnOnRemoteUnlock), .noRoomToSplit, .fileIsOnItsWay, .hasFullPlan,
            .simulatorNotInFront, .needsNewerXcode, .onlyOnIPad
        ] + InputBlockReason.allCases.map { .macRefuses($0) }
        keys.append(contentsOf: blocks.flatMap { [$0.reason.key, $0.nextStep.key] })

        for key in keys {
            #expect(localizable.strings[key] != nil, "Missing Localizable.xcstrings entry for model key: \(key)")
        }
    }

    private func hasForbiddenViolation(
        in violations: [StringCatalogViolation],
        key: String,
        language: String
    ) -> Bool {
        violations.contains {
            if case .forbiddenSelfBuildOrWebLink(key: key, language: language, token: _) = $0 {
                return true
            }
            return false
        }
    }

    private func loadUsageDescriptions(from infoPlistURL: URL) throws -> [String: String] {
        let data = try Data(contentsOf: infoPlistURL)
        let plist = try #require(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        var descriptions: [String: String] = [:]
        for (key, value) in plist where key.hasSuffix("UsageDescription") {
            if let text = value as? String {
                descriptions[key] = text
            }
        }
        return descriptions
    }

    private func repositoryRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}

private enum StringCatalogTestFixtures {
    static let defectiveCatalogJSON = """
    {
      "sourceLanguage": "en-GB",
      "strings": {
        "Connect to %@ (%lld routes)": {
          "localizations": {
            "en-GB": {
              "stringUnit": { "state": "translated", "value": "Connect to %1$@ (%2$#@routes@)" },
              "substitutions": {
                "routes": {
                  "argNum": 2,
                  "formatSpecifier": "lld",
                  "variations": {
                    "plural": {
                      "one": { "stringUnit": { "state": "translated", "value": "%arg route" } },
                      "other": { "stringUnit": { "state": "translated", "value": "%arg routes" } }
                    }
                  }
                }
              }
            },
            "fr": {
              "stringUnit": { "state": "translated", "value": "Se connecter à %1$@ (%2$#@routes@)" },
              "substitutions": {
                "routes": {
                  "argNum": 2,
                  "formatSpecifier": "lld",
                  "variations": {
                    "plural": {
                      "other": { "stringUnit": { "state": "translated", "value": "%arg trajets" } }
                    }
                  }
                }
              }
            },
            "ja": {
              "stringUnit": { "state": "translated", "value": "%1$@ に接続" }
            },
            "de": {
              "stringUnit": { "state": "translated", "value": "Mit %1$@ verbinden (%2$lld Routen)" }
            }
          }
        },
        "%lld files": {
          "localizations": {
            "en-GB": {
              "variations": {
                "plural": {
                  "one": { "stringUnit": { "state": "translated", "value": "%lld file" } },
                  "other": { "stringUnit": { "state": "translated", "value": "%lld files" } }
                }
              }
            },
            "fr": { "stringUnit": { "state": "translated", "value": "%lld fichiers" } },
            "de": {
              "variations": {
                "plural": {
                  "one": { "stringUnit": { "state": "translated", "value": "%lld Datei" } },
                  "other": { "stringUnit": { "state": "translated", "value": "%lld Dateien" } }
                }
              }
            },
            "ja": { "stringUnit": { "state": "translated", "value": "%lld件のファイル" } }
          }
        },
        "Removed %lld (%@), %lld.": {
          "localizations": {
            "en-GB": {
              "stringUnit": { "state": "translated", "value": "Removed %1$#@items@ (%2$@), %3$#@skipped@." },
              "substitutions": {
                "items": {
                  "argNum": 1,
                  "formatSpecifier": "lld",
                  "variations": {
                    "plural": {
                      "one": { "stringUnit": { "state": "translated", "value": "%arg item" } },
                      "other": { "stringUnit": { "state": "translated", "value": "%arg items" } }
                    }
                  }
                },
                "skipped": {
                  "argNum": 3,
                  "formatSpecifier": "lld",
                  "variations": {
                    "plural": {
                      "one": { "stringUnit": { "state": "translated", "value": "skipped %arg" } },
                      "other": { "stringUnit": { "state": "translated", "value": "skipped %arg" } }
                    }
                  }
                }
              }
            },
            "fr": {
              "stringUnit": { "state": "translated", "value": "%1$#@items@ (%2$@), %3$lld ignorés. (%%3$#@skipped@)" },
              "substitutions": {
                "items": {
                  "argNum": 1,
                  "formatSpecifier": "lld",
                  "variations": {
                    "plural": {
                      "one": { "stringUnit": { "state": "translated", "value": "%arg élément" } },
                      "other": { "stringUnit": { "state": "translated", "value": "%arg éléments" } }
                    }
                  }
                },
                "skipped": {
                  "argNum": 3,
                  "formatSpecifier": "lld",
                  "variations": {
                    "plural": {
                      "one": { "stringUnit": { "state": "translated", "value": "%arg ignoré" } },
                      "other": { "stringUnit": { "state": "translated", "value": "%arg ignorés" } }
                    }
                  }
                }
              }
            },
            "de": {
              "stringUnit": { "state": "translated", "value": "%1$#@items@ (%2$@), %3$#@skipped@." },
              "substitutions": {
                "items": {
                  "argNum": 1,
                  "formatSpecifier": "lld",
                  "variations": {
                    "plural": {
                      "one": { "stringUnit": { "state": "translated", "value": "%arg Objekt" } },
                      "other": { "stringUnit": { "state": "translated", "value": "%arg Objekte" } }
                    }
                  }
                },
                "skipped": {
                  "argNum": 3,
                  "formatSpecifier": "lld",
                  "variations": {
                    "plural": {
                      "one": { "stringUnit": { "state": "translated", "value": "%arg übersprungen" } },
                      "other": { "stringUnit": { "state": "translated", "value": "%arg übersprungen" } }
                    }
                  }
                }
              }
            },
            "ja": {
              "stringUnit": { "state": "translated", "value": "%1$lld件(%2$@)、%3$lld件スキップ" }
            }
          }
        },
        "App Title": {
          "localizations": {
            "en-GB": { "stringUnit": { "state": "translated", "value": "Vetro" } },
            "fr": { "stringUnit": { "state": "translated", "value": "   " } },
            "ja": { "stringUnit": { "state": "translated", "value": "Build with VETRO_DISABLE_BILLING" } }
          }
        },
        "External": {
          "localizations": {
            "en-GB": { "stringUnit": { "state": "translated", "value": "Visit https://example.com" } },
            "fr": { "stringUnit": { "state": "translated", "value": "Self-built app" } },
            "ja": { "stringUnit": { "state": "translated", "value": "Vetro" } }
          }
        },
        "BareLink": {
          "localizations": {
            "en-GB": { "stringUnit": { "state": "translated", "value": "Vetro" } },
            "de": { "stringUnit": { "state": "translated", "value": "请访问 示例.中国/guide。" } },
            "fr": {
              "stringUnit": {
                "state": "translated",
                "value": "Vous pouvez vous-même compiler l’application."
              }
            },
            "ja": { "stringUnit": { "state": "translated", "value": "vetro.рф/guide" } }
          }
        }
      },
      "version": "1.0"
    }
    """
}
