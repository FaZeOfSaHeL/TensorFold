# TensorFold PC 0.8.0

Der Windows-Begleiter verbindet ein iPhone mit Ollama auf deinem PC. Er läuft nur bei geöffnetem Programm. Die iPhone-App funktioniert weiterhin ohne PC.

## Einrichten

1. Verwende Windows 11 mit Windows PowerShell 5.1, Node.js 22 oder neuer und einem lokal installierten Ollama-Modell. Prüfe mit `ollama list`, welche Modelle vorhanden sind. Starte Ollama. Der Begleiter spricht ausschließlich mit dem lokalen Dienst auf 127.0.0.1, Port 11434. Verwende ausschließlich vertrauenswürdige lokale Modelle. Der Begleiter filtert bekannte Cloud-Einträge aus der Modellliste.
2. Lade den Ordner `pc` herunter. Mindestens TensorFold-PC.cmd, bridge.mjs und cert.mjs müssen zusammen in einem Ordner liegen. Starte TensorFold-PC.cmd per Doppelklick. Zusätzliche npm-Pakete sind nicht erforderlich.
3. Wähle die Nummer der privaten LAN- oder WLAN-Verbindung, über die dein iPhone erreichbar ist. Verwende ausschließlich dein eigenes, vertrauenswürdiges Netz. Das Programm ändert weder Firewall noch Router. Der PC muss vom iPhone auf TCP-Port 18443 erreichbar sein. Keine Portweiterleitung ins Internet einrichten.
4. Lass die Ordnerabfrage leer oder gib einen eigens dafür vorbereiteten Unterordner an. Kontrolliere die angezeigte Liste und bestätige mit **ja**. Bis dahin läuft kein Server.
5. Übertrage den vollständigen Einmalcode ab TF1 über einen privaten, geschützten Weg auf das iPhone. Füge ihn unter **PC verbinden** ein und tippe auf **PC koppeln**. Erlaube TensorFold den Zugriff auf das lokale Netzwerk. Halte den Code geheim. Wer ihn zuerst verwendet, kann auf die freigegebenen Dateien und Modelle zugreifen.
6. Wähle das gewünschte Modell und aktiviere **Chats vom PC beantworten lassen**. Der PC erhält deine Anfrage, den reinen Text der letzten 16 Nachrichten ohne frühere Anhänge, die Systemanweisungen und relevante persönliche Notizen. Den aktuellen Dokumenttext sendest du nach Bestätigung mit. Der Begleiter protokolliert weder Anfragen noch Antworten. Für das Verhalten deiner lokalen Ollama-Installation gelten deren eigene Einstellungen.

## Verbindung und Dateien

- **Beenden** geht mit Strg+C oder durch Schließen des PC-Fensters. Jeder Start erzeugt ein neues selbstsigniertes TLS-Zertifikat und einen neuen Einmalcode. Die App prüft den SHA-256-Fingerabdruck aus dem Code und ersetzt diesen bei der Kopplung durch einen zufälligen Geräteschlüssel im iPhone-Schlüsselbund. Eine Sitzung erlaubt genau eine Kopplung. Nach sieben Tagen das PC-Programm erneut starten.
- **Nach einem App-Neustart** genügt bei laufendem Begleiter ein Tipp auf **Verbindung aktualisieren** und erneutes Aktivieren. Nach PC-Neustart, gelöschter Kopplung oder abgebrochener Ersteinrichtung starte den Begleiter für einen neuen Code neu. Bei einem Fehler im Schlüsselbund prüfe die Signierung in ESign.
- **Dateien** sind optional. Der Begleiter lädt beim Start bis zu 100 sichtbare UTF-8-Textdateien im gewählten Ordner in den Arbeitsspeicher. Er akzeptiert die Endungen TXT, MD, JSON und CSV bis je 120.000 Byte. Unterordner, Punktdateien, symbolische Links und mehrfach verlinkte Dateien bleiben außen vor. Prüfe die Liste auch auf Dateien, die der Explorer möglicherweise ausblendet. Änderungen oder Löschungen am PC werden erst nach Neustart berücksichtigt. Die App kann einzelne Texte an einen Entwurf anhängen. Der Begleiter kann weder PC-Dateien ändern noch Befehle vom iPhone ausführen.
- **Grenzen** sind private IPv4-Netze, ein laufender Chat, bis zu 1 MiB pro Chat-Anfrage und vier Minuten für die Modellantwort. Bei Fehlern zuerst Ollama, die gewählte Verbindung und den lokalen Netzwerkzugriff kontrollieren. Für einen Endgerätetest muss eine signierte iPhone-App mit funktionierendem Schlüsselbund installiert sein.

## Lokaler Selbsttest

Unter Windows im Ordner pc mit `node test.mjs` testen. Der Test startet einen Ollama-Ersatz und einen TLS-Server nur auf 127.0.0.1. Testdaten liegen in einem temporären Verzeichnis und werden anschließend entfernt. Er benötigt keine Modelle, keine realen Dokumente und keine LAN-Freigabe.

Mit Xcode auf dem Mac prüft `bash pc/test-trust.sh` aus dem Projektverzeichnis, ob der Swift-Code ein Testzertifikat für 127.0.0.1 akzeptiert und abweichende Adressen oder Fingerabdrücke zurückweist. Das Zertifikat gilt nur für den Test und wird nicht im Schlüsselbund installiert.
