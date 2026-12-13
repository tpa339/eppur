# Status · move_AI
Zustand: aktiv
Aktualisiert: 2026-12-13

## Nächster Schritt
Beta-Tester (Intel) als Collaborator auf tpa339/eppur einladen; er installiert v1.1 per Agent-Prompt aus der README und testet Mistral.

## Zuletzt
- 2026-12-13: v1.3.2: Spracherkennungs-API: Anbieter Requesty (router.requesty.ai), Modellauswahl je Anbieter (OpenRouter und Requesty: Whisper large-v3 und large-v3-turbo). Upload als 16 kHz mono (bis 9-mal kleiner, Wartezeit ca. 2 s statt 5–22 s), Dateien über 10 min in Teilen (Requesty-Grenze 32 MB). Knopf „Speichern & testen“ schickt 0,5 s Stille an die API. Diagnose leiser Eingang: Safari hielt das Mikrofon offen und dämpfte Eppur ca. 100-fach; nach ⌘Q normal.
- 2026-12-04: Wörterbuch: feste Ersetzungen „falsch -> richtig“ (z. B. „SARS -> SaaS“), ganzes Wort, nur mit Korrektur, nicht in Meetings (Nutzerwunsch). Dienst gebaut, installiert, per `/v1/correct` und `/v1/transcribe` geprüft. App gebaut, nicht installiert. Nicht committet.
- 2026-12-04: Meeting-Modus per install.sh installiert, vom Nutzer im echten Anruf bestätigt. Nicht committet.
- 2026-12-04: Meeting-Modus wie bei Notion: erkanntes Meeting → Karte „Mitschreiben? Ja/Nein“ (60 s, ohne Antwort keine Aufnahme), Erkennung standardmäßig an; von Hand über Menü (⌘M) oder Hauptfenster. Davor: Meeting-Mitschrift: Erkennung über Core-Audio-Prozessliste (Meeting-App hält Mikrofon), zwei Spuren Mikrofon „Ich“ + Systemton „Gegenüber“ (Process-Tap), Abschnitte laufend transkribiert, Echo-Filter satzweise. Dienst: `/v1/summarize` + MCP `summarize_transcript`. Builds grün, `Eppur/scripts/test-meeting.sh` PASS (Kopfhörer + Lautsprecher). Nicht installiert, kein echter Anruf getestet.
- 2026-11-18: Diagnose „Fn geht nicht mehr“: Fn wird erkannt, Aufnahme scheitert in AudioRecorder.start (installTap: Eingang 24 kHz, Engine erwartet noch 48 kHz nach Wechsel des Mikrofons). Nicht das macOS-Update.
- 2026-11-17: v1.2 (Video-Transkription) committet, gepusht, GitHub-Release v1.2 mit Eppur-1.2.zip angelegt. Repo war privat (Update-Prüfung bekam 404) → jetzt öffentlich; Release-API und ZIP-Download anonym geprüft (200).
- 2026-11-17: Videodateien (mp4, mov, m4v, …) transkribieren: App löst die Tonspur per AVAssetExportSession als m4a in den Sitzungsordner (Video wird nicht kopiert), Fehlermeldung bei Video ohne Ton; Drop/Dateiauswahl/Texte angepasst. Build ok; Herauslösen + Parakeet am Test-MP4 geprüft. Nicht committet, nicht in /Applications installiert.
- 2026-11-14: v1.1 für Intel: Build-Ziel macOS 26, Universal-App (arm64+x86_64); auf Intel kein lokaler Dienst, Spracherkennung per API mit Anbieter-Auswahl (Standard Mistral `voxtral-small-transcribe-3-0`, OpenRouter, eigene). Update-Funktion über GitHub Releases (Signaturprüfung gegen eigenes Zertifikat, Tausch + Neustart). `Eppur/scripts/release.sh` (Universal-ZIP + GitHub-Release). Intel-Teil unter Rosetta gestartet (kein Dienst gestartet), v1.1 in /Applications, Freigaben erhalten. Mistral-API mit echtem Schlüssel und Update-Ablauf Ende-zu-Ende noch ungetestet.
- 2026-11-12: Hauptfenster „Eppur“ (MainWindow.swift): öffnet per Klick aufs App-Symbol; alles in einem Fenster (Seiten Jetzt/Transkripte/Einstellungen/Einrichtung, keine separaten Fenster mehr). Bühne „Höre zu“ mit Wellenform, Einstellungen als anklickbarer Satz inkl. Modelle mit Statuspunkt, letzte 3 Transkripte, Audio-Drop. Gestaltung danach beruhigt (Nutzerwunsch: keine Verläufe): native Fensterleiste mit Seitenumschalter, Systemfarben hell/dunkel, Akzent Indigo (AccentColor). Gebaut, vom Nutzer getestet und für gut befunden (2026-11-13), auf GitHub gepusht.

## To-dos
- [x] Meeting-Modus im echten Anruf getestet (Nutzer: „hat geklappt“, 2026-12-04)
- [ ] Meeting-Modus: Stummschalten > 15 s, AirPods-Wechsel im Anruf, Lautsprecher statt Kopfhörer prüfen
- [ ] Zusammenfassung: Qwen 2B ordnet Aufgaben teils falsch zu – mit externer API vergleichen
- [ ] AudioRecorder: Format-Fehler bei Mikrofonwechsel beheben (Engine je Aufnahme neu/Konfigurationswechsel beachten)
- [x] Metal Toolchain installieren
- [x] Dienst bauen, Modelle laden, Latenz Parakeet + Qwen messen
- [x] `install.sh` ausführen
- [x] `install.sh` erneut ausführen (yt-dlp-Fix)
- [ ] Video-Transkription in der laufenden App testen (Drop + Dateiauswahl)
- [ ] Korrektur an echten Diktaten prüfen (bisher nur synthetische Sprache)
- [ ] Fragezeichen bei gesprochenen Fragen (Qwen setzt teils Punkt)
- [ ] Fn-Erkennung, Overlays, Auto-Einfügen im echten Gebrauch testen
- [ ] Fn-Taste in Systemeinstellungen → Tastatur auf „Keine Aktion“ stellen
- [ ] Optional: Qwen3-ASR 1.7B als zweite Engine; CTC-Vokabular-Boosting von FluidAudio prüfen
- [x] MCP-Server und CLI für Agenten
- [ ] MCP mit echtem Claude-Code-Client testen
- [x] Stabile Code-Signatur (lokales Zertifikat, Entscheidung Nutzer)
- [x] Alte MoveAI-Einträge in Datenschutz-Einstellungen entfernen und Freigaben einmal neu erteilen
- [ ] Später: automatische Session-Zuordnung
- [x] Bundle-ID und Datenordner auf Eppur umgestellt
- [x] Restliche interne Namen angleichen
- [x] Name „Eppur“ geprüft: keine App/kein Repo gefunden (Markenregister nicht direkt abgefragt)
- [ ] Vor öffentlicher Freigabe: Markenregister (EUIPO/DPMA) direkt prüfen
- [ ] GitHub-Release (ZIP, unsigniert mit Anleitung; ohne lokalen Dienst in der App) – v1.1 vorbereitet
- [ ] Mistral-Transkription mit echtem Schlüssel testen (Beta-Tester, Intel)
- [ ] Update-Funktion Ende-zu-Ende testen: installierte 1.1 → „Nach Updates suchen“ → 1.2
- [ ] Veröffentlichung auf GitHub vorbereiten (README, Lizenz, Build-Anleitung); fertige App-Downloads bräuchten Developer ID + Notarisierung (99 $/Jahr)

- [ ] Externe Korrektur mit echtem API-Schlüssel testen (Fehlerfälle geprüft)
- [ ] Optional: altes Zertifikat „MoveAI Local Signing“ und Ordner `Application Support/MoveAI` entfernen
- [x] Neues App-Icon und Menüleisten-Symbol

## Entscheidungen
- [x] Update-Funktion bei privatem Repo → Repo öffentlich gemacht (Nutzerentscheidung, 2026-11-17); Historie vorher auf Secrets/persönliche Daten geprüft
- [x] Repo-Sichtbarkeit → privat lassen, Release anlegen (2026-11-14); automatische Update-Suche funktioniert damit nur bei öffentlichem Repo
- [x] Neues App-Icon → D (bewegtes „e“) mit Mauszeiger, Wahl Nutzer
- [x] Variante D → D2 (gerades „e“ mit Spuren, heller Zeiger daneben), Wahl Nutzer
- [x] App-Name → Eppur (Galilei: „Eppur si muove“ – mit Grundannahmen brechen)
- [x] Signatur → lokales Zertifikat (kein Apple-Account)
- [x] Veröffentlichung → Open Source ohne Developer-Account (selbst bauen per `install.sh`)
- [x] Apple SpeechAnalyzer raus → Nutzer unzufrieden mit Qualität
- [x] Engine: Parakeet TDT 0.6B v3 (Standard), Korrektur: Qwen 3.5 2B → schnell, lokal, gute Deutsch-Abdeckung
- [x] SenseVoice Small nicht übernehmen → kein Deutsch (nur zh/yue/en/ja/ko)
- [x] Modelle in separatem lokalem Dienst statt in der App → eine Modellinstanz für App, Agenten und Skripte (API-Wunsch); umgeht Paketintegration ins neue Xcode-Projektformat
- [x] Erst Zwischenablage + Auto-Einfügen, automatische Session-Zuordnung später
