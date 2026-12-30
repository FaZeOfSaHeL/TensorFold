# TensorFold 1.2.0 · Build 30

[IPA für ESign direkt laden](https://raw.githubusercontent.com/FaZeOfSaHeL/TensorFold/231e49b50e7a0d8acf416398789a96689dc69889/TensorFold-1.2.0-Build30-ESign.ipa) · [Geprüfter Build](https://github.com/FaZeOfSaHeL/TensorFold/actions/runs/52656853902/job/162955274389)

SHA-256 `ffaf4ffb12a8eb075dc648e724c3a79b68386d7d5b4d5aa4752fb942dcb84baf`

Die IPA ist unsigniert. Wenn du bereits TensorFold installiert hast, sichere vor dem Update die wichtigen Chats und behalte in ESign die bisherige App-ID und Signieridentität bei. Vermeide eine Deinstallation, damit die lokalen Daten erhalten bleiben können. Für Widgets und Kurzbefehle müssen Signatur und Berechtigungen passen.

Testversion für iOS ab 18.0. Dieser Zweig enthält den aus dem Build von 0.7.0 wiederhergestellten Swift-Quellcode. Die native Engine wird als geprüfte externe Bibliothek v0.4.0 eingebunden.

## iPhone Live

Öffne in einem normalen lokalen Chat das Menü „…“ und dann „iPhone Live“. Alternativ öffnet /live den Planer. Du findest ihn auch unter Gerätezugriff. Aktiviere dort die lokalen Werkzeuge und wähle „Nachfragen“. Dein iPhone fragt bei Bedarf nach weiteren Berechtigungen.

**Erster Versuch ohne Modell**

1. Tippe auf die Vorlage „Webseite live durchsuchen“ und auf „Schritte prüfen“.
2. Lies den Plan. „Webseite aufrufen“ öffnet die angezeigte Adresse im Internet. Die Webansicht verwendet einen eigenen, flüchtigen Datenspeicher. Ein Wechsel zu anderen Domains in dieser Ansicht ist gesperrt.
3. Mit der Option zum automatischen Fortfahren sucht und scrollt TensorFold auf der Seite. Stopp beendet die nächsten Aktionen.

**Eigene Aufträge**

Mit „Mit KI planen“ erstellt das lokale Textmodell einen Vorschlag für bis zu acht Schritte. Es erhält für diesen Plan nur deinen Auftrag, den Zeitpunkt und die Liste der möglichen Aktionen. Prüfe den Vorschlag. Für iOS-Übergaben, Internetzugriffe und Änderungen bestätigst du den jeweiligen Schritt. Eine Webaktion verbindet sich nach deiner Freigabe auch dann mit dem Internet, wenn der Chat selbst offline ist.

Du kannst Aktionen auch als einzelne Zeilen eingeben. „Termin Treffen“ öffnet den Kalendereditor. „Route Berlin Hauptbahnhof“ übergibt das Ziel an Karten. Bei Nachrichten und E-Mails wählst du Empfänger und Versand im iOS-Dialog.

**Apple Kurzbefehle und Routinen**

Öffne „Routinen & Automationen“, um einen Ablauf zu speichern oder ihn als Vorlage einzusetzen. Für eine persönliche Automation in Apple Kurzbefehle kannst du „TensorFold-Routine aufrufen“ mit dem gespeicherten Namen verwenden. Den Auslöser bestimmst du in iOS. Der Ablauf öffnet sich zur Prüfung. Aktivierst du Lernen, merkt sich die App während der Sitzung erfolgreich erledigte Schritte und schlägt wiederholte Abläufe zum Speichern vor. Speichere keine Geheimnisse in den Schritttexten.

Für einen Rückgabetest erstellst du in Kurzbefehle einen Ablauf „Arbeit“ mit der letzten Aktion „Text“ und dem Inhalt „Fertig“. Setze in iPhone Live diese drei Zeilen ein.

    Kurzbefehl Arbeit | 45
    Prüfe Fertig
    Akku

TensorFold kann die Textausgabe, einen Abbruch oder eine Fehlermeldung zuordnen. Die Prüfung sucht nach dem angegebenen Text. Eine Rückgabe beweist keine Änderung in einer anderen App. Ein abgebrochener oder von der App-Sperre unterbrochener Ablauf kann bereits Auswirkungen haben. Prüfe das vor einem erneuten Start. Bei ausbleibender Antwort kannst du selbst zurückkehren. Die automatische Fortsetzung ist auf Textsuche und Scrollen in der eigenen Webseite, Akkustand, Wartezeiten und Ergebnisprüfungen begrenzt.

**Bildschirm & Live-Hilfe**

Für ein Einzelbild wähle ein Bildschirmfoto. Alternativ verbindest du in Apple Kurzbefehle die Aktion zum Aufnehmen eines Bildschirmfotos mit „Bildschirmfoto in TensorFold analysieren“ und legst diesen Ablauf auf die Aktionstaste. Diese Aktion öffnet die Auswahl und liefert erkannten Text an den aufrufenden Kurzbefehl. Überprüfe dessen weitere Schritte.

Die in dieser IPA verfügbare Bildschirmübertragung verwendet ReplayKit. Für ReplayKit müssen die App und FoldBroadcast.appex mit derselben App-Gruppe group.org.bobclawblaw.tensorfold-qwen4.live signiert sein. Ohne diese Freigabe oder bei entfernter Erweiterung bleibt die Einzelbildfunktion verfügbar. Die IPA enthält keine Zertifikate oder Provisioning-Profile.

Starte die Übertragung sichtbar in iOS, wechsle zur gewünschten Ansicht und kehre vor dem Stoppen zu TensorFold zurück. Eine Sitzung dauert maximal fünf Minuten. Bei ReplayKit gibt die Erweiterung das letzte Bild über einen geschützten lokalen Zwischenspeicher weiter. Beende die Übertragung am roten iOS-Symbol. Die App-Sperre kann die Sitzung beim Wechsel beenden. Geschützte Inhalte können ausgeblendet sein. Kein Mitschnitt des Mikrofons, kein freies Tippen in anderen Apps.

Die Antwort auf eine Frage bezieht sich auf das letzte Bild bei einem lokalen Modell mit Bildunterstützung, sonst auf den erkannten Text. Obsidian-Wissen ist optional. Das Speichern läuft über eine Notizvorschau im freigegebenen Vault. Für ein gemeinsames Gedächtnis muss derselbe Vault separat zwischen den Geräten synchronisiert sein. Die PC-Zweitmeinung sendet nach Prüfung nur den angezeigten Text und einen Erklärungsauftrag an den gekoppelten Rechner. Entferne persönliche Daten vor dem Senden.

## Was ich kann

Mit `/funktionen` siehst du die verfügbaren Bereiche und den aktuellen Status. TensorFold gibt dem jeweiligen Modell in jedem normalen Chat eine knappe Funktionsübersicht. Je nach Aufgabe erhält es konkrete Bedienwege sowie Informationen zum gewählten Modell, zu Webmodus, PC-Verbindung, Obsidian und Freigaben. Der Hinweis ändert keine Berechtigungen. Eine reine Funktionsfrage löst lokal keine automatische Web- oder Notizsuche aus. Der temporäre Chat erhält eine eingeschränkte Übersicht. Das Modell kann sich irren. Prüfe vor dem Starten eines Werkzeugs die Angaben in der App.

## Gedächtnis, Deep Research und Wiki-Pflege

- Unter **Globus → Obsidian** merkt sich die App freigegebene Ordner. Das semantische Gedächtnis verbindet Worttreffer mit lokal berechneten Vektoren. Auch persönliche Notizen und die manuelle Wissensablage unterstützen die Bedeutungssuche. Prüfe bei mehrdeutigen Treffern den verlinkten Beleg. Für die Textgenerierung brauchst du weiterhin ein Chatmodell.
- Für eine einzelne Recherche gib `/deep Frage` ein. Im Globusmenü bleibt **Deep Research** bis zum Umschalten oder Neustart aktiv. Die Recherche erstellt Suchvarianten aus deiner öffentlichen Anfrage, prüft Lücken und liest bis zu acht HTTPS-Seiten. Treffer ohne lesbaren Seitentext sind gekennzeichnet. Die Quellen stehen am Bericht. Der mobile PC-Modus und temporäre Chats bleiben offline. Nur bei ausdrücklicher Auswahl vergleicht das lokale Modell die Ergebnisse auch mit Obsidian.
- **Wiki-Pflege** prüft beim lokalen Abruf und beim Öffnen Links, mögliche Widersprüche, Quellen und neue oder geänderte Dateien in Raw (Markdown, TXT), TensorFold und Output (Markdown). Jede Freigabe beginnt mit einer Vorschau. Die optionale automatische Übernahme gilt nur für den gewählten Vault. Neue Quellen erhalten eine gekennzeichnete, ungeprüfte Textauswahl unter Wiki/sources und Ergänzungen in index.md, overview.md und log.md. Manuell belegte Quellen werden übersprungen. Textvergleiche sind Hinweise. Die Prüfung umfasst pro Durchlauf bis zu 8.192 Dateien mit insgesamt 32 MiB, höchstens 2 MiB pro Datei und 24 Eingänge zum Eintragen. Originaldateien bleiben erhalten. Bei gemeinsamem Speicher empfiehlt sich die automatische Übernahme auf einem Gerät. Synchronisierung und Sicherung des Vaults erfolgen separat.
- Das eingebettete Modell basiert auf [potion-multilingual-128M](https://huggingface.co/minishlab/potion-multilingual-128M) von MinishLab. Das Buildskript `scripts/pack_memory.py` prüft die beiden Originaldateien, nutzt ein normalisiertes Vokabular und quantisiert die Vektoren auf vier Bit. Bei einem manuellen Build Memory.vec zusammen mit [Memory-LICENSE.txt](scripts/Memory-LICENSE.txt) vor dem Signieren in das App-Bundle kopieren.

## Mit dem Obsidian-Dashboard arbeiten

Öffne **Globus → Obsidian → Dashboard** beim gewünschten Vault oder gib `/obsidian` im normalen Chat ein. Mehrere Ordner lassen sich getrennt öffnen. Ein Beispiel für eine gespeicherte Suche ist `/obsidian path:"Wiki" task-todo:Test`.

| Vorhaben | So geht es |
| --- | --- |
| Etwas festhalten | `/notiz Text` öffnet einen Entwurf. Wähle eine Vorlage oder übernimm Diktat, Foto, Dokument, Scan oder Skizze. Lege unter **Arbeitsbereich und Schnellzugriffe** deine Startansicht, vier Vorlagen und fünf Markdown-Tasten fest. |
| Webseite sichern | `/notiz https://example.org` trägt die Adresse im Web Clipper ein. Die Seite wird erst nach Bestätigung angefordert. Markiere einen Auszug und ergänze deine Einordnung. Bei Seiten, die ihren Inhalt erst per JavaScript laden, übernimm markierten Text aus Safari. Prüfe Inhalte aus externen Quellen vor dem Speichern. |
| Überblick gewinnen | `/projekte` öffnet die Projektspalten. **Aufgaben** sammelt Checkboxen und Fälligkeiten. Bei Wiederholungen kann eine neue Aufgabe folgen. **Planung** oder `/tag` zeigt Termine und Tagesnotizen. `/woche` sammelt Änderungen, offene Fragen und die nächsten Schritte. |
| Wissen verknüpfen | Öffne eine Notiz für Rückverweise, semantisch verwandte Notizen, Folien und lokalen Graphen. Exportiere eine Auswahl als Canvas oder lege das mitgelieferte Bases-Dashboard im Vault an. |
| Aussagen prüfen | **Zu prüfen** zeigt mögliche Abweichungen zwischen Angaben zu demselben Thema. Vergleiche beide Belege, lege eine verlinkte Entscheidungsnotiz an oder bestätige einen neuen Belegstatus. Ein Unterschied kann auch eine Entwicklung im Zeitverlauf sein. Die Erkennung nutzt übereinstimmende Feldnamen und einfache Textmuster. |
| Spezialansichten nutzen | Personen und Projekte lassen sich verknüpfen. **Entwicklung** bündelt Fehler, Lösungen und technische Entscheidungen. **Finanzen** summiert strukturierte Beträge je Währung. **Karte** zeigt gespeicherte Koordinaten offline. **Alle** öffnet die vollständige Navigation. |

Auf dem iPhone kannst du in [Kurzbefehle](https://support.apple.com/de-de/guide/shortcuts/apd163eb9f95/ios) einen eigenen Kurzbefehl zum Teilen von Text und URLs anlegen. Füge die Aktion **Text oder Link für Obsidian vorbereiten** hinzu, verwende die Kurzbefehleingabe als Text und aktiviere die Anzeige im Teilen-Menü. Der Entwurf bleibt bis zur Übernahme im Arbeitsspeicher. Unabhängig davon öffnen „Notiz erfassen“ und das Widget eine leere Erfassung.

Unter **Automatische Berichte und Vorlagen** kannst du neue Tagesnotizen und Wochenberichte aktivieren. Der erste Aufruf der Übersicht am jeweiligen Tag oder in der Woche legt die fehlende Datei an. Du kannst `{{Datum}}` und `{{Wochentag}}` in Vorlagen verwenden. Die Berichte entstehen lokal aus den Notizen. Eine zusätzliche Auswertung im KI-Chat startest du ausdrücklich. Die Automatik arbeitet im Vordergrund. Wähle für denselben synchronisierten Vault vorzugsweise nur ein Gerät aus.

Die Übersicht verarbeitet bis zu 8.192 Markdown- und Raw-Textdateien innerhalb ihres Lesebudgets, je Datei höchstens 256 KiB. Prüfe Hinweise auf ausgelassene Dateien. Neue Notizen und Berichte liegen unter `TensorFold/`. Einmalige Änderungen an Aufgaben, Status und Belegstand erfordern eine Vorschau und einen unveränderten Dateistand. TensorFold legt davor eine lokale Kopie an. `Raw/` bleibt schreibgeschützt. Richte zusätzlich eine Sicherung deines Vaults ein. Die Funktionen sind direkt integriert und benötigen keine Community-Erweiterungen.

### Quellen und Paketbestandteile

- Das deutsche Synonymwörterbuch ist eine gefilterte und normalisierte Bearbeitung von [OpenThesaurus](https://www.openthesaurus.de/about/download) unter [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Die Bearbeitung in [OpenThesaurus.txt](scripts/OpenThesaurus.txt) steht unter derselben Lizenz. Siehe [Erzeugung und Prüfsumme](scripts/german_nouns.py).
- [Offline-Karte, Canvas und Bases](notebook/NOTICE.md) und [PDFKit](https://developer.apple.com/documentation/pdfkit/pdfpage/string). Die Webrecherche wertet bei abrufbaren PDF-Dateien eine vorhandene Textebene bis zu den Größen- und Seitenlimits aus. Für gescannte Dokumente nutze den lokalen Import.
- Für lokale Builds enthält der Workflow alle Schritte für Modell, Wörterbuch, Python, Dashboard, Vorlagen und Hinweise. `python3 scripts/pack_notebook.py Notebook.html` erzeugt die lokale Webansicht ohne externe Skripte oder Kartenanfragen.

## Automatisches Obsidian-Wissen

1. Öffne im normalen Chat den Globus, dann „Obsidian“ und „Vault als Wissen hinzufügen“. Wähle den Hauptordner in Dateien. Weitere Vaults kannst du einzeln hinzufügen.
2. Lass „Automatisch als Wissen nutzen“ aktiv. Die Ordnerauswahl bleibt nach dem Neustart gespeichert. „Bestand prüfen“ zeigt, wie viele lokale Dateien verfügbar sind. Lade fehlende Cloud-Dateien in der Dateien-App herunter.
3. Stelle deine Frage mit passenden Begriffen im lokalen Chat. Wähle „Offline“, wenn die Frage aktuell klingende Wörter enthält und du keine Websuche möchtest. Öffne „Obsidian“ an der Antwort, um die verwendeten Pfade zu sehen.

TensorFold erfasst Markdown und Textdateien unter Raw. Bei jeder lokalen Anfrage aktualisiert es die Suche anhand geänderter Dateien. Passende Ausschnitte werden als Quellen behandelt. Der Index bleibt im Arbeitsspeicher. Lokale Chatverläufe enthalten die Quellpfade und die Antwort kann private Informationen zitieren. Temporäre Chats, PC-Modus und gewöhnliche Webrecherchen erhalten keine automatischen Notizauszüge. Eine Synchronisierung der beiden Vaults erfolgt separat.

„Entfernen“ vergisst eine Ordnerfreigabe. Die Notizen bleiben erhalten.

## Weitere Funktionen

Im Chat öffnet der Globus das Menü für Web, Python, Gerätezugriff und Obsidian.

- „Obsidian“ öffnet den gewählten Vault aus der Dateien-App. Suche Markdown-Notizen nach Titel oder Pfad, prüfe die Vorschau und tippe auf „An Chat anhängen“. Über die Raute unter einer Antwort kannst du sie als neue Markdown-Datei im Unterordner „TensorFold“ speichern. Unter „Speichern“ kannst du auch das Gespräch übernehmen. Bestehende Dateien werden nicht überschrieben. Diese manuelle Freigabe endet im Hintergrund. Für die Synchronisierung zwischen Geräten brauchst du deinen eigenen Obsidian-Sync oder einen anderen gemeinsamen Speicher.

- „Vollzugriff“ unter Web sucht mit FreeSerp und liest bis zu sechs öffentliche HTTPS-Seiten. Fragen zu den Fähigkeiten von TensorFold bleiben lokal, sofern du keine ausdrückliche Suche verlangst. Du kannst bis zu sechs Suchbegriffe oder direkte HTTPS-Links mit `||` trennen. Keine privaten Daten eingeben. Im PC-Modus und in temporären Chats bleibt die Websuche aus.
- Mit „Python für KI-Antworten“ kann das Modell Programme zur Prüfung vorschlagen. Öffne die Konsole direkt oder mit `/python print(6 * 7)`. Erst „Ausführen“ startet den Code auf dem iPhone. Die Umgebung startet für jeden Lauf neu, nutzt Pyodide und hat keinen direkten Geräte- oder Internetzugriff. Die Ausgabe kannst du als Textdatei an den Chat anhängen.
- „Gerätezugriff“ zeigt die iOS-Rechte und lässt dich einen Ordner auswählen. Das automatische Obsidian-Wissen hat eine eigene Ordnerauswahl. „Alle iOS-Freigaben“ bleibt auf die von iOS zugelassenen Funktionen beschränkt. Der Ordnerzugriff und dieser erweiterte Modus enden beim Wechsel in den Hintergrund. Bereits erteilte Systemrechte kannst du in den iOS-Einstellungen ändern.
- Zum Erstellen der IPA fügt der Workflow die geprüfte Offline-Python-Umgebung vor dem Signieren in das App-Paket ein. Bei manuellen Builds vor der Signatur `python3 scripts/pack_python.py "$app/PythonBox.html"` mit dem Pfad zum App-Paket als `$app` ausführen. Die Lizenztexte liegen im erzeugten HTML-Dokument.

## Neu in Build 23

Die Eingabeleiste im Chat sitzt über der Bildschirmtastatur. Über das Tastatursymbol neben den Chatfunktionen lässt sich die Tastatur schließen. Lange Entwürfe scrollen im Textfeld. Während der Eingabe bleibt mehr Platz für den Chat, Anhänge lassen sich mit einem Tipp wieder ausklappen. Die vier Startvorschläge erscheinen nur bei leerem Entwurf. Bereits gespeicherte Texte bleiben erhalten.

## Neu in Build 22

Der Fortschritt beim Modell-Download erscheint direkt am Download und in einer kompakten Anzeige. Tippe auf die Anzeige, um Einzelheiten zu sehen. Bei noch unbekannter Größe zeigt die App den aktuellen Schritt an. Lass TensorFold während langer Übertragungen im Vordergrund. Wähle nach einer Unterbrechung dasselbe Paket, um vorhandene Teildateien zu nutzen.

## Neu in Build 21

- **GGUF** läuft lokal über [llama.cpp b13791](https://github.com/ggml-org/llama.cpp/releases/tag/b13791). Wähle unter „Modelle“ eine einzelne vollständig geladene GGUF-Datei für Text aus oder lege sie in „Models“ ab. Bei Problemen mit Metal kannst du vor dem Laden „nur mit CPU“ wählen. Nutze kleine, vertrauenswürdige Modelle. Bildprojektoren, gesplittete Dateien und reine Embedding-Modelle sind hier nicht vorgesehen. Die Modellarchitektur und das Chatformat müssen zur Bibliothek passen. Der Kontext beträgt je nach Modell und Einstellung bis zu 8.192 Token.
- **Chat-Synchronisierung** in „Einstellungen“ verwendet einen von dir gewählten Ordner, beispielsweise auf iCloud Drive. Du wählst Chats ausdrücklich aus. Für ein weiteres Gerät benötigst du den Ordner und den geheimen Kopplungscode. Bewahre ihn getrennt und sicher auf. Der verschlüsselte Abgleich umfasst Gesprächstexte, Titel und Projektzuordnung. Medien, Entwürfe, temporäre Chats und Modellgewichte bleiben lokal. Bei konkurrierenden Änderungen können Konfliktkopien entstehen. Der automatische Abgleich läuft im Vordergrund. Auf dem anderen Gerät müssen die Dateien heruntergeladen sein.
- **GitHub** erlaubt das Durchsuchen von Repositories, Textbearbeitung auf Arbeitszweigen, die Prüfung der Änderungen, Commits, Pull Requests und den Blick auf Actions. Zum Schreiben braucht die App eine eigene GitHub-Autorisierung. Verwende ein auf das gewünschte Repository beschränktes Zugriffstoken und nur die benötigten Rechte. Gib Zugangsdaten ausschließlich in das vorgesehene geschützte Eingabefeld auf deinem Gerät ein. Jede Veröffentlichung wird separat bestätigt.
- **Widgets und Live-Aktivitäten** öffnen App-Bereiche beziehungsweise zeigen auf Wunsch Dauer und Status laufender Antworten. Keine Chattexte auf dem Sperrbildschirm. Temporäre Chats bleiben ausgenommen. Das Signierprogramm muss das Widget und das eingebettete Framework korrekt mitsignieren. Je nach Profil ist für die Erweiterung eine weitere App-ID erforderlich.

## Im Chat schneller arbeiten

- **Kurzbefehle** öffnet die Hilfe und die Liste der Erinnerungen. Gib /merke mit einem kurzen Fakt ein, /erinnere 10m Pause für eine lokale Erinnerung oder /web mit einer Suchfrage. Vor dem Speichern oder Absenden erscheint die gewählte Aktion zur Prüfung. /compact fasst einen ausreichend langen TensorFold-Qwen4-Chat zusammen.
- **Lokales Wissen** ist über das Chatmenü oder /wissen verfügbar. Übernimm ausdrücklich ausgewählte Dokumentauszüge und Notizen in die lokale Sammlung. Bis zu sechs Fundstellen lassen sich mit Quellen als ein Anhang vorbereiten.
- **Tabelle und Diagramm** verarbeitet CSV, TSV oder eingefügte Daten direkt auf dem Gerät. /diagramm öffnet die Ansicht. Wähle eine Spalte für Säulen- oder Liniengrafiken und exportiere bei Bedarf ein PNG. Prüfe bei langen Dateien den Hinweis auf gekürzte Eingaben.
- **Vorschau** zeigt statische HTML-, CSS- und SVG-Codeblöcke ohne Skriptausführung und ohne externe Ressourcen. Der Originalcode lässt sich als Text sichern.

## Vorhandene Modelle

„Modell automatisch laden“ ist standardmäßig aktiv. TensorFold sucht beim Start im eigenen Verzeichnis Documents/Models nach Modellpaketen und bevorzugt den letzten erfolgreichen Ladevorgang. Gibt es keinen Treffer, nimmt die App ein vorhandenes Paket. Die Auswahl wird nach erfolgreichem Laden gespeichert. Eine bewusste manuelle Entladung bleibt beim Wechsel in den Hintergrund erhalten.

Ist ein Modell in einer anderen App gespeichert, kann iOS den Zugriff auf dessen Ordner verhindern. Falls der Anbieter ihn in „Dateien“ zur Auswahl freigibt, unter **Modelle → Vorhandenen Modellordner verknüpfen** den direkt über config.json liegenden, vollständig lokal verfügbaren Ordner auswählen. TensorFold speichert die Freigabe, ohne das Modell zu kopieren. „Verknüpfung lösen“ entfernt die Freigabe in der App, ohne Dateien zu löschen. Fehlt der Ordner, prüfe zuerst die bisherige Installation. Die iOS-Freigabe kann ablaufen.

## Im Chat

- Entwürfe, Antwortversionen, Projektzuordnung und das Archiv findest du im Verlauf. Chat-Sicherungen liegen im App-Ordner. Sichere wichtige Dateien vor dem Aktualisieren separat.
- Während einer Antwort kannst du Textaufträge einreihen. Sie werden bei aktivem Chat mit dem gleichen Modell nacheinander abgearbeitet. Nach einem Neustart in den Aufgaben fortsetzen. Anhänge einzeln bestätigen.
- Im Dokumentdialog bis zu acht Dateien wählen, bei Bedarf Stichwörter eingeben und den Auszug vor dem Anhängen prüfen. PDF, Bilder mit Texterkennung, UTF-8-Text, DOCX, XLSX und ZIP mit Textdateien werden mit Größenlimits gelesen. Layout, Formeln und Grafiken können verloren gehen. Quellenangaben des Modells prüfen.
- Web oder Auto im Chat ausdrücklich aktivieren. Mit zwei senkrechten Strichen zwischen den Eingaben lassen sich bis zu drei Suchanfragen oder öffentliche HTTPS-Links kombinieren. Die App verwendet FreeSerp und öffnet direkt eingegebene URLs selbst. Ergebnisse hängen von externen Diensten ab.
- Die Einstellungen bieten persönliche Notizen, Leistung, Werkzeuge, App-Sperre, Stimme, Chat-Sicherungen und einen manuellen Versionscheck. Die App-Sperre schützt die Ansicht. Im Dateien-Ordner zugängliche Daten werden davon nicht erfasst.
- Der optionale [PC-Begleiter](pc/README.md) verbindet den Chat nach manueller Kopplung mit einem lokalen Ollama-Modell. Ein freigegebener Textordner ist optional. Der PC-Modus ist beim Start aus.
- In der Kurzbefehle-App gibt es „Chat öffnen“. Die Aktion kann der Aktionstaste zugeordnet werden, falls iOS sie nach dem Signieren anbietet.

## Temporäre Chats und persönliche Notizen

Im Chatmenü kannst du mit einem geladenen lokalen Modell einen temporären Chat beginnen. Er schreibt keinen Verlauf, keine Entwürfe und keine Chatbilder in den App-Ordner. Beim Wechsel zu einem anderen Chat wird der temporäre Inhalt verworfen. Web, persönliche Notizen, Werkzeuge, PC-Inferenz und Warteschlange bleiben in diesem Modus aus. Von dir geteilte oder kopierte Texte, ursprüngliche Dateien und die gewählte Diktierfunktion liegen außerhalb dieser Verlaufsoption.

Unter **Einstellungen → Assistent und Gedächtnis** kannst du Namen und Anweisungen als Profile speichern. Notizen gehören zu allen Chats oder zum aktiven Projekt. „Immer berücksichtigen“ gibt ihnen Vorrang im begrenzten Kontext. Optional kann iOS neben gemeinsamen Wörtern ähnliche Aussagen berücksichtigen, wenn lokale Spracheinbettungen zur Verfügung stehen. Alte Antworten können weiterhin auf frühere Notizen Bezug nehmen.

## Chatverlauf

- Mit **Auszug im Chat speichern** lässt sich beim Anhängen der ausgelesene Text für spätere Sitzungen behalten. Die Option ist pro Dokument standardmäßig aus. Das Original wird nicht kopiert. Gekürzter Text bleibt gekürzt.
- Bei aktivierter Option steht der Text in der lokalen Chat-JSON unter Documents/Chats. Der Ordner ist für die iOS-Dateifreigabe freigegeben. Auch ohne Textkopie können Antworten und Zusammenfassungen Inhalte wiedergeben. Der normale Markdown-Export hängt den Quelltext des Dokuments nicht an.
- Alte Chats bleiben lesbar. Fehlende Dokumenttexte müssen erneut angehängt werden. Ein fehlender Zusammenfassungsstand führt zum erneuten Einlesen des verfügbaren Verlaufs innerhalb des Kontextlimits. Dabei können sich Inhalte wiederholen.
- Beim erneuten Generieren bleibt die letzte Antwort gespeichert, bis eine neue, nicht leere Antwort vollständig vorliegt. Bei Abbruch oder Fehler wird die vorherige Antwort wieder angezeigt.
- Bei Speicherproblemen bleibt der aktive Chat offen. Dateien mit Lesefehlern werden gemeldet und beim Laden nicht verändert.

## Testen und bauen

1. Auf macOS mit Xcode die Speichertests mit bash tests/run.sh ausführen. Für lokale GGUF-Tests zuerst bash scripts/fetch_gguf.sh und danach bash tests/gguf.sh starten. Das kleine Sprachmodell dient nur dem Test und ist nicht Teil der IPA.
2. Der Workflow in .github/workflows/ipa.yml führt die Tests aus, prüft die Engine und baut die unsignierte ARM64-IPA für ein echtes iPhone. Der Modell-Download ist separat.
3. Das Artefakt TensorFold-ESign enthält TensorFoldQwen4-unsigned.ipa. Signierung und Installation erfolgen getrennt. Es werden keine privaten Signierschlüssel benötigt, um den Build zu erstellen.

## Gerätetest

Vor dem Test die bestehenden Chats sichern. Diese Version behält die ursprüngliche Bundle-ID. Testen lässt sie sich getrennt mit einer eigenen Test-ID beim Signieren, soweit das Signierungsprofil das unterstützt.

1. Kurzen Beispieltext mit Testzahl anhängen, Speicherung einschalten und Antwort abwarten. Chat wechseln, App schließen und wieder öffnen. Erneut nach der Zahl fragen und die Antwort neu generieren.
2. Mit ausgeschalteter Option wiederholen. Nach erneutem Laden muss ein Hinweis am Dateinamen erscheinen. Die bisherige Antwort darf bei fehlendem Anhang nicht durch einen erneuten Versuch entfernt werden.
3. Verlauf nach mehreren Nachrichten zusammenfassen. Drei weitere Frage-Antwort-Paare senden, App neu öffnen und die erste der drei Zusatzfragen prüfen.
4. Eine Kopie eines älteren Chats mit einem Anhang ohne gespeicherten Text öffnen. Das Original vor dem Test außerhalb der App aufbewahren.
5. Eine Antwort neu erzeugen und während der Textausgabe abbrechen. Die bisherige Antwort muss auch nach dem Neustart vorhanden sein.
6. Mehrere lokale Modelle bereitstellen, eines laden und die App erneut öffnen. Sie sollte das letzte Modell laden. Anschließend den Start mit einem über „Dateien“ verknüpften Ordner prüfen. Beim Lösen der Verknüpfung müssen die Quelldateien erhalten bleiben.
