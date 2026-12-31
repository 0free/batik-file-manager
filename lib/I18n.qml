import QtQuick

pragma Singleton

// Interface language handling. Every user visible string goes through
// t("key"), the translations live in separate files under lib/lang/.
Item {
    id: i18n

    property string language: "en"

    // Languages that are written from right to left.
    readonly property var rtlLanguages: ["ar", "he", "fa", "ur"]

    readonly property bool rtl: rtlLanguages.indexOf(language) !== -1

    // Alignment used for text that follows the interface direction.
    readonly property int alignment: rtl ? Text.AlignRight : Text.AlignLeft

    // Locale used for dates and numbers.
    function locale() {
        return Qt.locale(localeName());
    }

    // The languages offered in the settings, shown with their own name.
    readonly property var languages: [
        { "code": "en", "name": "English" },
        { "code": "ar", "name": "العربية" },
        { "code": "de", "name": "Deutsch" },
        { "code": "es", "name": "Español" },
        { "code": "fr", "name": "Français" },
        { "code": "it", "name": "Italiano" },
        { "code": "pt", "name": "Português" },
        { "code": "ru", "name": "Русский" },
        { "code": "tr", "name": "Türkçe" },
        { "code": "zh", "name": "中文" }
    ]

    function localeName() {
        switch (language) {
        case "zh":
            return "zh_CN";
        case "pt":
            return "pt_BR";
        }
        return language;
    }

    function languageName(code) {
        for (var i = 0; i < languages.length; i++) {
            if (languages[i].code === code)
                return languages[i].name;
        }
        return code;
    }

    Component.onCompleted: {
        _ready = true;
        reloadTranslations();
    }

    // The translations are loaded again whenever the language changes, so
    // that the texts follow the language that is picked in the settings.
    onLanguageChanged: {
        if (_ready)
            reloadTranslations();
    }

    property bool _ready: false
    property int reloadGeneration: 0

    // Load the texts of the language that is used, English is the fallback
    // for the keys a language does not have.
    function reloadTranslations() {
        var generation = ++reloadGeneration;
        loadLanguage(language, generation);
        if (language !== "en")
            loadFallback("en", generation);
        else
            fallbackTranslations = {};
    }

    function loadLanguage(code, generation) {
        loadFile(code, true, generation);
    }

    function loadFallback(code, generation) {
        loadFile(code, false, generation);
    }

    // The file of a language is read. The component is ready right away for
    // a file of the disk, but if it is not, the texts are taken as soon as
    // it has been loaded. The address carries a changing tail: Qt keeps a
    // component that was read from an address, and without it the strings
    // of a file that the editor has just written would stay the old ones.
    function loadFile(code, primary, generation) {
        var component = Qt.createComponent(Qt.resolvedUrl("lang/" + code + ".qml")
            + "?reads=" + Date.now());
        if (component.status === Component.Ready) {
            if (generation === reloadGeneration)
                applyFile(component, primary);
            component.destroy();
            return;
        }
        component.statusChanged.connect(function () {
            if (component.status === Component.Ready) {
                if (generation === reloadGeneration)
                    applyFile(component, primary);
                component.destroy();
            } else if (component.status === Component.Error) {
                // Do not keep a broken component alive forever.
                component.destroy();
            }
        });
    }

    function applyFile(component, primary) {
        var obj = component.createObject(i18n);
        if (!obj)
            return;
        if (primary)
            translations = obj.translations;
        else
            fallbackTranslations = obj.translations;
        obj.destroy();
    }

    // The strings of a language, for the editor of the settings. The
    // file is read on the spot; a language that cannot be read gives
    // no strings. As in loadFile, the address carries a changing tail,
    // so that a file the editor has just written is read again.
    function stringsOf(code) {
        var component = Qt.createComponent(Qt.resolvedUrl("lang/" + code + ".qml")
            + "?reads=" + Date.now());
        if (component.status !== Component.Ready) {
            component.destroy();
            return ({});
        }
        var obj = component.createObject(i18n);
        if (!obj) {
            component.destroy();
            return ({});
        }
        var result = obj.translations;
        obj.destroy();
        component.destroy();
        return result;
    }

    property var translations: ({})

    property var fallbackTranslations: ({})

    // Translated text with optional {0}, {1} ... placeholders.
    function t(key) {
        var text = undefined;
        if (translations && translations[key] !== undefined)
            text = translations[key];
        else if (fallbackTranslations && fallbackTranslations[key] !== undefined)
            text = fallbackTranslations[key];
        if (text === undefined)
            return key;
        // Every placeholder is replaced in one pass, so a value that holds
        // a placeholder or a dollar sign is put in as it stands.
        var values = [];
        for (var i = 1; i < arguments.length; i++)
            values[i - 1] = arguments[i];
        return text.replace(/\{(\d+)\}/g, function (match, index) {
            var value = values[Number(index)];
            return value === undefined ? match : String(value);
        });
    }
}
