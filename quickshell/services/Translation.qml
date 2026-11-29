pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common

Singleton {
    id: root

    readonly property var translations: translationFileView.loadedCode === root.languageCode
        ? translationFileView.translations : ({})
    readonly property var generatedTranslations: generatedTranslationFileView.loadedCode === root.languageCode
        ? generatedTranslationFileView.translations : ({})
    property var availableLanguages: ["en_US"]
    property var availableGeneratedLanguages: []
    property var allAvailableLanguages: {
        const combined = new Set([...root.availableLanguages, ...root.availableGeneratedLanguages]);
        return Array.from(combined).sort();
    }
    property bool isScanning: scanLanguagesProcess.running
    property string translationKeepSuffix: "/*keep*/"
    property string translationsDir: Quickshell.shellPath("translations")
    property string generatedTranslationsDir: Directories.shellConfig + "/translations"

    readonly property var languageNames: ({
        "de_DE": "Deutsch",
        "en_US": "English",
        "he_HE": "עברית",
        "id_ID": "Bahasa Indonesia",
        "it_IT": "Italiano",
        "ja_JP": "日本語",
        "pt_BR": "Português (Brasil)",
        "ru_RU": "Русский",
        "tr_TR": "Türkçe",
        "uk_UA": "Українська",
        "vi_VN": "Tiếng Việt",
        "zh_CN": "简体中文"
    })

    function displayLanguage(code) {
        return root.languageNames[code] ?? code
    }

    property string languageCode: {
        var configLang = Config?.options.language.ui ?? "auto";

        if (configLang !== "auto")
            return configLang;

        const systemLang = Qt.locale().name;
        return root.allAvailableLanguages.includes(systemLang) ? systemLang : "en_US";
    }

    TranslationScanner {
        id: scanLanguagesProcess
        translationsDir: root.translationsDir
        onLanguagesScanned: (languages) => {
            root.availableLanguages = [...languages];
        }
    }

    TranslationScanner {
        id: scanGeneratedLanguagesProcess
        translationsDir: root.generatedTranslationsDir
        onLanguagesScanned: (languages) => {
            root.availableGeneratedLanguages = [...languages];
        }
    }

    TranslationReader {
        id: translationFileView
        translationsDir: root.translationsDir
    }

    TranslationReader {
        id: generatedTranslationFileView
        translationsDir: root.generatedTranslationsDir
        printErrors: false
    }

    function tr(text) {
        // Special cases
        if (!text) return "";
        var key = text.toString();
        const builtIn = root.translations[key];
        const generated = root.generatedTranslations[key];
        let translation = typeof builtIn === "string" && builtIn.length > 0 ? builtIn
            : typeof generated === "string" && generated.length > 0 ? generated : key;
        if (translation.endsWith(root.translationKeepSuffix)) {
            translation = translation.substring(0, translation.length - root.translationKeepSuffix.length).trim();
        }
        return translation;
    }

    component TranslationScanner: Process {
        id: translationScanner
        required property string translationsDir
        signal languagesScanned(var languages)

        command: ["find", translationScanner.translationsDir, "-name", "*.json", "-exec", "basename", "{}", ".json", ";"]
        running: true

        stdout: StdioCollector {
            id: languagesCollector
            onStreamFinished: {
                const output = languagesCollector.text;
                const files = output.trim().split('\n').map(f => f.trim()).filter(f => f.length > 0);
                translationScanner.languagesScanned(files);
            }
        }

        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0) {
                translationScanner.languagesScanned(["en_US"]);
            }
        }
    }

    component TranslationReader: FileView {
        id: translationReader
        required property string translationsDir
        property string loadedCode: ""
        property var translations: ({})
        readonly property string requestedCode: root.languageCode
        path: `${translationsDir}/${requestedCode}.json`
        preload: true

        onLoaded: {
            try {
                const data = JSON.parse(text());
                translationReader.translations = data && typeof data === "object" && !Array.isArray(data)
                    ? data : ({});
            } catch (e) {
                console.log("[Translation] Failed to load translations:", e);
                translationReader.translations = ({});
            }
            translationReader.loadedCode = requestedCode;
        }
        onLoadFailed: error => {
            translationReader.translations = ({});
            translationReader.loadedCode = requestedCode;
        }
    }
}
