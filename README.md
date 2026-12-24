# VisionDash iOS — Client natif complet pour dashcam DDPAI (N5 Dual)

Application iOS native **SwiftUI** (iOS 16.0+, plein écran natif y compris iPhone 16 / 17 Pro Max) adaptée et étendue à partir de [pwrtux/visiondash](https://github.com/pwrtux/visiondash) (licence MIT), pour contrôler une dashcam DDPAI en local sans l'application officielle ni serveur cloud.

## Fonctionnalités v2.1

- **Authentification & Session DDPAI (`AuthSessionManager`)** : gestion complète `API_RequestSessionID` → `API_Login` (`Authorization: Basic` + `Cookie: JSESSIONID`) → `API_HeartBeat` toutes les 12 s → `API_Logout`, identifiants stockés dans le **Keychain iOS**, avec repli transparent sur l'en-tête `doi-lel: 1`.
- **Menu Diagnostic & Export Logs (`DiagnosticService`)** : sonde en lecture seule (écran/iOS, réseau Wi-Fi `en0`, ports TCP, auth/cookies, ~30 commandes API DDPAI, RTSP `OPTIONS`/`DESCRIBE` + SDP, logs runtime), masquage automatique des identifiants/coordonnées activable, et export JSON vers **Fichiers iOS** (`Documents/Diagnostics/`) ou partage en 1 clic.
- **Auto-détection IP Wi-Fi (`NetworkDiscovery`)** : lecture de l'interface `en0`, calcul automatique de la passerelle et sondage parallèle (`193.168.0.1`, `192.168.0.1`, `192.168.1.1`, `192.168.6.254`, `192.168.42.1`).
- **Caméra en direct (Live RTSP intégré)** : lecture directe du flux H.264/H.265 (`rtsp://<ip>/liveRTSP/av4` Avant & `/av5` Arrière) via **MobileVLCKit**, overlay télémétrie GPS, bascule Avant/Arrière, plein écran paysage, capture photo instantanée, micro et enregistrement.
- **Timeline chronologique continue** : frise interactive glissable (zoom 15 min / 1 h / 4 h, sélecteur de jour, marqueurs d'événements/parking), synchronisation du curseur en direct pendant la lecture, enchaînement automatique au clip suivant et retour vers le **DIRECT** en 1 clic.
- **Album, Miniatures & Découpage (Trim)** : miniatures vidéo mises en cache, navigation Avant / Arrière / Événements / Parking / eMMC interne, téléchargement streaming, découpage MP4 (`AVAssetExportSession`), export vers **Photos** et accès dans l'app **Fichiers**.
- **GPS & Télémétrie** : carte `MapKit` affichant la position et les traces GPS téléchargées (NMEA/JSON), état radar, caméra arrière et santé SMART SD.
- **Réglages complets DDPAI & Console Lab** : synchronisation date/heure, résolution/débit, volume haut-parleur, éditeur dynamique `API_GeneralQuery` / `API_GeneralSave`, calibration ADAS, formatage SD / eMMC, redémarrage Wi-Fi / caméra, et console API brute `/vcam/cmd.cgi`.

## Récupérer et installer `VisionDash.ipa` sur iPhone

1. Ouvrir l'onglet **Actions** du dépôt GitHub → dernier run **Build iOS IPA (VisionDash)** → télécharger l'artifact **`VisionDash-iOS-IPA`** (contient `VisionDash.ipa`).
2. Le fichier `VisionDash.ipa` produit en CI est **non signé** (`CODE_SIGNING_ALLOWED=NO`). Signez-le avec votre Apple ID via **AltStore**, **SideStore** ou **Sideloadly** pour l'installer sur iPhone.
3. Connectez l'iPhone au Wi-Fi de la caméra (`DDPAI_XXXX`), ouvrez **VisionDash** et acceptez la permission **Réseau local** iOS.

## Attribution & Licence

Adapté sous licence **MIT** à partir de [`pwrtux/visiondash`](https://github.com/pwrtux/visiondash).  
Projet non officiel à but éducatif et d'analyse en laboratoire, non affilié à DDPAI.
