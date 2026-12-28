# TensorFold 0.7.1 · Build 10

**[IPA für ESign direkt herunterladen · 3,70 MB](https://raw.githubusercontent.com/FaZeOfSaHeL/TensorFold/refs/heads/test/tensorfold-0.7.1/TensorFold-0.7.1-Build10-ESign.ipa)**

Die IPA ist unsigniert. Auf dem iPhone die Datei in Safari laden, in ESign importieren und dort signieren. Wer seine Modelle und Chats behalten möchte, sollte die bestehende App vor dem Update sichern, ihre Bundle-ID beibehalten und eine passende Signierung verwenden. Die bisherige App nicht löschen.

SHA-256 `66f33714daf89fc4c7dc476708c10b7f75f311ce219c255bdb56148b80e6dcb7`

Testversion für iOS ab 18.0. Dieser Zweig enthält den aus dem Build von 0.7.0 wiederhergestellten Swift-Quellcode. Die native Engine wird als geprüfte externe Bibliothek v0.4.0 eingebunden.

## Vorhandene Modelle

„Modell automatisch laden“ ist standardmäßig aktiv. TensorFold sucht beim Start im eigenen Verzeichnis Documents/Models nach Modellpaketen und bevorzugt den letzten erfolgreichen Ladevorgang. Gibt es keinen Treffer, nimmt die App ein vorhandenes Paket. Die Auswahl wird nach erfolgreichem Laden gespeichert. Eine bewusste manuelle Entladung bleibt beim Wechsel in den Hintergrund erhalten.

Ist ein Modell in einer anderen App gespeichert, kann iOS den Zugriff auf dessen Ordner verhindern. Falls der Anbieter ihn in „Dateien“ zur Auswahl freigibt, unter **Modelle → Vorhandenen Modellordner verknüpfen** den direkt über config.json liegenden, vollständig lokal verfügbaren Ordner auswählen. TensorFold speichert die Freigabe, ohne das Modell zu kopieren. „Verknüpfung lösen“ entfernt die Freigabe in der App, ohne Dateien zu löschen. Fehlt der Ordner, prüfe zuerst die bisherige Installation. Die iOS-Freigabe kann ablaufen.

## App-Symbol

Das gefaltete T wird über den Xcode-Asset-Katalog eingebunden. Das optionale Logo-Update 0.7.0 (7.2) verwendet die ursprüngliche Bundle-ID und das bisherige Programm. Es enthält nur das neue Symbol. Der optionale CI-Schritt für dieses Update benötigt das zeitlich befristete Original-Artefakt von Build 7. Der Hauptbuild ist unabhängig davon.

## Chatverlauf

- Mit **Dokumenttext im Chat speichern** lässt sich beim Anhängen der ausgelesene Text für spätere Sitzungen behalten. Die Option ist pro Dokument standardmäßig aus. Das Original wird nicht kopiert. Gekürzter Text bleibt gekürzt.
- Bei aktivierter Option steht der Text in der lokalen Chat-JSON unter Documents/Chats. Der Ordner ist für die iOS-Dateifreigabe freigegeben. Auch ohne Textkopie können Antworten und Zusammenfassungen Inhalte wiedergeben. Der normale Markdown-Export hängt den Quelltext des Dokuments nicht an.
- Alte Chats bleiben lesbar. Fehlende Dokumenttexte müssen erneut angehängt werden. Ein fehlender Zusammenfassungsstand führt zum erneuten Einlesen des verfügbaren Verlaufs innerhalb des Kontextlimits. Dabei können sich Inhalte wiederholen.
- Beim erneuten Generieren bleibt die letzte Antwort gespeichert, bis eine neue, nicht leere Antwort vollständig vorliegt. Bei Abbruch oder Fehler wird die vorherige Antwort wieder angezeigt.
- Bei Speicherproblemen bleibt der aktive Chat offen. Dateien mit Lesefehlern werden gemeldet und beim Laden nicht verändert.

## Testen und bauen

1. Auf macOS mit Xcode die lokalen Speichertests über bash tests/run.sh starten.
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
