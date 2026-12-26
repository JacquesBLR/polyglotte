import XCTest

/// Rejoue une vraie séance sur le simulateur et garde une image de chaque étape. L'app est celle
/// qu'`outils/construire.sh` a compilée ; elle parle au vrai serveur du projet, préréglé.
/// Lancement : `outils/essais.sh [iphone|ipad] [nom du test]`.
@MainActor
final class EssaisEcran: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.jacquesblr.polyglotte")
    private let accueil = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() async throws {
        continueAfterFailure = false
        app.launch()
    }

    private func photo(_ nom: String) {
        let p = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        p.name = nom
        p.lifetime = .keepAlways
        add(p)
    }

    /// React Native n'expose pas ses boutons comme des boutons : on cherche par libellé, quel que
    /// soit le type de l'élément.
    private func element(_ libelle: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", libelle)).firstMatch
    }

    private func elements(commencantPar debut: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", debut))
    }

    private func attendre(_ e: XCUIElement, _ quoi: String, _ t: TimeInterval = 20) {
        XCTAssertTrue(e.waitForExistence(timeout: t), "pas vu : \(quoi)")
    }

    /// Fait défiler jusqu'à ce que l'élément soit touchable, puis le touche.
    private func toucher(_ libelle: String, _ quoi: String) {
        let e = element(libelle)
        attendre(e, quoi)
        var essais = 0
        while !e.isHittable && essais < 8 {
            app.swipeUp()
            essais += 1
        }
        XCTAssertTrue(e.isHittable, "pas touchable : \(quoi)")
        e.tap()
    }

    /// Attend que le tuteur ait fini `n` répliques : le bouton « Répéter » n'apparaît sous une
    /// réplique qu'une fois celle-ci entièrement reçue.
    private func attendreRepliques(_ n: Int, _ t: TimeInterval = 120) {
        let finies = elements(commencantPar: "🎤 Répéter")
        let fin = Date().addingTimeInterval(t)
        while finies.count < n && Date() < fin { usleep(500_000) }
        XCTAssertGreaterThanOrEqual(finies.count, n, "le tuteur n'a pas fini sa réplique n° \(n) en \(Int(t)) s")
    }

    private var erreurAffichee: String? {
        let e = app.staticTexts.matching(NSPredicate(format:
            "label CONTAINS[c] 'injoignable' OR label CONTAINS[c] 'erreur' OR label CONTAINS[c] 'impossible'")).firstMatch
        return e.exists ? e.label : nil
    }

    func test1Conversation() {
        attendre(element("Polyglotte"), "l'accueil")
        sleep(1)
        photo("1-accueil")

        toucher("🎙️ Commencer la conversation", "le bouton de conversation")
        let champ = app.textFields.firstMatch
        attendre(champ, "le champ de saisie")
        attendreRepliques(1)
        XCTAssertNil(erreurAffichee, "le tuteur a répondu par une erreur")
        sleep(1)
        photo("2-ouverture")

        // Ce que l'élève tape doit rester visible au-dessus du clavier. Le constat est gardé pour
        // la fin : la séance se joue en entier, images comprises, même si le champ est recouvert.
        let clavier = app.keyboards.firstMatch
        func releve(_ quand: String) {
            print("ESSAI · \(quand) : champ \(champ.frame), clavier \(clavier.exists ? "\(clavier.frame)" : "absent")")
        }
        champ.tap()
        sleep(2)
        releve("clavier ouvert")
        photo("3a-clavier-ouvert")
        champ.typeText("Hola! Em dic Jacques i soc de França. Ahir jo va anar al mercat.")
        sleep(3)
        releve("après la saisie")
        photo("3-clavier")
        let recouvert = clavier.exists && champ.frame.maxY > clavier.frame.minY + 1
        let constat = "le clavier recouvre le champ de saisie (champ \(champ.frame), clavier \(clavier.frame))"
        champ.typeText("\n")
        attendreRepliques(2)
        XCTAssertNil(erreurAffichee, "le tuteur a répondu par une erreur")
        sleep(1)
        photo("4-reponse")

        toucher("✅", "le bouton de fin de séance")
        attendre(app.staticTexts["📋 Résumé de session"], "le résumé de séance", 120)
        sleep(1)
        photo("5-resume")
        XCTAssertFalse(recouvert, constat)
    }

    func test2Ecrans() {
        attendre(element("Polyglotte"), "l'accueil")
        toucher("⚙️", "les réglages")
        attendre(element("Enregistrer"), "la fenêtre de réglages")
        sleep(1)
        photo("6-reglages")
        // Le bas de la feuille : la version, et les boutons au-dessus de l'indicateur d'accueil.
        let version = elements(commencantPar: "Polyglotte 2.").firstMatch
        attendre(version, "la version affichée")
        var essais = 0
        while !version.isHittable && essais < 8 { app.swipeUp(); essais += 1 }
        XCTAssertTrue(version.isHittable, "la version reste hors de l'écran")
        photo("7-reglages-bas")
        toucher("Annuler", "le bouton Annuler des réglages")

        toucher("🧠 Grammaire", "le bouton Grammaire")
        attendre(element("🧠 Grammaire"), "l'écran Grammaire")
        sleep(2)
        photo("8-grammaire")
        toucher("←", "le retour")

        toucher("✍️ Exercices", "le bouton Exercices")
        sleep(2)
        photo("9-exercices")
        toucher("←", "le retour")

        toucher("📊 Progrès", "le bouton Progrès")
        sleep(2)
        photo("10-progres")
        toucher("←", "le retour")

        app.swipeDown()
        toucher("Voir le programme du niveau →", "le lien du parcours")
        sleep(2)
        photo("11-parcours")
    }

    /// Le micro : autorisations système, puis ce que l'app en dit. Le simulateur n'a personne à
    /// écouter ; on vérifie que le geste aboutit à un état lisible, pas à un plantage. Le tuteur
    /// lit sa réplique à voix haute : le micro s'ouvre par-dessus la voix, comme le ferait un
    /// élève pressé.
    func test3Micro() {
        attendre(element("Polyglotte"), "l'accueil")
        essaiMicro(images: ["12-autorisation", "13-ecoute", "14-micro-fin"])
    }

    /// Le même geste, lecture à voix haute coupée dans les réglages : si le micro ne tient que
    /// dans ce cas, c'est la voix qui le gêne.
    func test4MicroSansVoix() {
        attendre(element("Polyglotte"), "l'accueil")
        toucher("⚙️", "les réglages")
        attendre(element("Enregistrer"), "la fenêtre de réglages")
        let libelle = element("Lire les réponses à voix haute")
        attendre(libelle, "le réglage de lecture à voix haute")
        var essais = 0
        while !libelle.isHittable && essais < 8 { app.swipeUp(); essais += 1 }
        XCTAssertTrue(libelle.isHittable, "le réglage de lecture reste hors de l'écran")
        let y = libelle.frame.midY
        let interrupteur = app.switches.allElementsBoundByIndex.first { abs($0.frame.midY - y) < 24 && $0.isHittable }
        XCTAssertNotNil(interrupteur, "interrupteur de lecture à voix haute introuvable")
        if interrupteur?.value as? String == "1" { interrupteur?.tap() }
        XCTAssertEqual(interrupteur?.value as? String, "0", "la lecture à voix haute est restée active")
        photo("15-voix-coupee")
        toucher("Enregistrer", "le bouton Enregistrer")
        essaiMicro(images: ["16-autorisation", "17-ecoute-sans-voix", "18-micro-fin-sans-voix"])
    }

    /// Quelqu'un parle. À lancer avec une phrase : `PHRASE=journaux/phrase.wav MOT=França
    /// outils/essais.sh iphone test5MicroEntend` la fait entendre au micro du Mac dès que
    /// l'écoute s'ouvre. Rien n'est tapé : une seconde réplique du tuteur ne peut venir que de la
    /// phrase reconnue. C'est la boucle orale complète. `MOT` est un mot attendu dans la phrase
    /// reconnue, telle que l'app l'affiche ; un mot de la langue apprise, pas un prénom (la
    /// reconnaissance catalane rend « Em dic Jacques… » tantôt avec, tantôt sans le prénom).
    func test5MicroEntend() throws {
        let milieu = ProcessInfo.processInfo.environment
        try XCTSkipUnless(milieu["PHRASE"] != nil,
            "sans phrase à faire entendre (PHRASE=… outils/essais.sh), personne ne parle")
        attendre(element("Polyglotte"), "l'accueil")
        ouvrirMicro(image: "19-autorisation")
        guard let etats = suivreEcoute(repliques: 2, image: "20-micro-entendu") else { return }
        // La phrase entendue s'affiche pendant l'écoute (🎤 « … »), puis devient la bulle de
        // l'élève. L'écoute peut finir avant que l'essai ne l'ait lue : la bulle fait alors foi.
        let entendu = etats.filter { $0.hasPrefix("🎤 «") }
        print("ESSAI · entendu : \(entendu.last ?? "(phrase non vue pendant l'écoute)")")
        if let mot = milieu["MOT"], !mot.isEmpty {
            XCTAssertTrue(entendu.contains { $0.localizedCaseInsensitiveContains(mot) } || textes(avec: mot).count > 0,
                "« \(mot) » n'apparaît pas dans ce que l'app a entendu : \(entendu.last ?? "rien")")
        }
        sleep(1)
        photo("21-reponse-a-la-voix")
    }

    /// La bascule vers le serveur vocal (#140). À lancer avec une phrase, comme test5MicroEntend.
    /// Une première phrase est reconnue par Apple ; iOS télécharge alors un modèle de
    /// reconnaissance que le simulateur ne sait pas charger, et les écoutes suivantes d'Apple
    /// échouent (#138). L'app ne doit pas afficher « Le micro est indisponible » : le micro du
    /// serveur s'ouvre à la place, la phrase jouée par le MacBook est transcrite par le serveur
    /// et le tuteur répond. Puis la même chose par « Répéter », qui note la prononciation.
    func test6MicroBascule() throws {
        let milieu = ProcessInfo.processInfo.environment
        try XCTSkipUnless(milieu["PHRASE"] != nil,
            "sans phrase à faire entendre (PHRASE=… outils/essais.sh), personne ne parle")
        attendre(element("Polyglotte"), "l'accueil")
        ouvrirMicro(image: "22-autorisation")
        guard suivreEcoute(repliques: 2, image: "23-premiere-phrase") != nil else { return }

        // Tant que le modèle n'est pas arrivé, Apple écoute encore : la phrase part au tuteur et
        // on recommence après sa réponse.
        let repliques = elements(commencantPar: "🎤 Répéter")
        var bascule = false
        for essai in 1...6 where !bascule {
            sleep(15)
            let avant = repliques.count
            toucher("🎤", "le micro")
            let etat = attendreMicroDuServeur()
            if etat.contains("retouche le micro") { bascule = true; break }
            if etat.localizedCaseInsensitiveContains("indisponible") {
                photo("24-micro-du-serveur")
                XCTFail("pas de bascule : l'app affiche « \(etat) »")
                return
            }
            print("ESSAI · écoute n° \(essai + 1) : pas de bascule, Apple écoute encore")
            let fin = Date().addingTimeInterval(60)
            while repliques.count == avant && !etatMicro.contains("rien entendu") && Date() < fin { usleep(500_000) }
        }
        photo("24-micro-du-serveur")
        XCTAssertTrue(bascule, "la reconnaissance d'Apple n'a jamais échoué : rien à basculer")
        XCTAssertNil(erreurAffichee, "une erreur est affichée pendant la bascule")

        // Le micro du serveur n'entend pas la fin de la phrase tout seul : on laisse le MacBook
        // la jouer, puis on retouche le micro pour l'envoyer.
        let mot = milieu["MOT"] ?? ""
        let vusAvant = mot.isEmpty ? 0 : textes(avec: mot).count
        let avant = repliques.count
        sleep(8)
        toucher("🎤", "le micro, pour envoyer")
        // Ce que l'app dit de l'envoi : « transcription en cours… », puis la bulle de l'élève, ou
        // un refus du serveur (« rien entendu », « Serveur vocal : erreur… »).
        var suite = ""
        let limite = Date().addingTimeInterval(120)
        while repliques.count <= avant && Date() < limite {
            let e = etatMicro
            if e != suite { suite = e; print("ESSAI · après l'envoi : \(e)") }
            if e.contains("rien entendu") || e.localizedCaseInsensitiveContains("serveur vocal") { break }
            usleep(500_000)
        }
        if repliques.count <= avant {
            photo("25-transcrit-par-le-serveur")
            XCTFail("le serveur n'a pas rendu la phrase : l'app affiche « \(suite) »")
            return
        }
        XCTAssertNil(erreurAffichee, "le tuteur a répondu par une erreur")
        if !mot.isEmpty {
            let vus = textes(avec: mot)
            print("ESSAI · textes avec « \(mot) » : \(vus.allElementsBoundByIndex.map(\.label))")
            XCTAssertGreaterThan(vus.count, vusAvant, "« \(mot) » n'apparaît pas dans ce que le serveur a transcrit")
        }
        sleep(1)
        photo("25-transcrit-par-le-serveur")

        // « Répéter » ouvre son propre micro : celui d'Apple échoue de nouveau, celui du serveur
        // prend la suite, et retoucher la puce envoie.
        let puce = repliques.element(boundBy: repliques.count - 1)
        var essais = 0
        while !puce.isHittable && essais < 8 { app.swipeUp(); essais += 1 }
        XCTAssertTrue(puce.isHittable, "la puce « Répéter » de la dernière réplique reste hors de l'écran")
        puce.tap()
        let etat = attendreMicroDuServeur()
        XCTAssertTrue(etat.contains("retouche le micro"), "« Répéter » : pas de bascule, l'app affiche « \(etat) »")
        sleep(8)
        photo("26-repeter-par-le-serveur")
        toucher("🎤 J'écoute…", "la puce de la répétition en cours, pour envoyer")
        let note = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", ".* — [0-9]+ %")).firstMatch
        attendre(note, "la note de la répétition", 60)
        print("ESSAI · répétition : \(note.label)")
        sleep(1)
        photo("27-repetition-notee")
    }

    /// Le micro vient de s'ouvrir et le MacBook va jouer la phrase : suit la ligne d'état jusqu'à
    /// ce que le tuteur ait fini sa réplique n° `repliques`. Rend les états lus, ou rien après
    /// avoir consigné l'échec si l'app annonce une erreur du micro.
    private func suivreEcoute(repliques n: Int, image: String) -> [String]? {
        var etats: [String] = []
        let repliques = elements(commencantPar: "🎤 Répéter")
        let fin = Date().addingTimeInterval(45)
        while Date() < fin && repliques.count < n {
            let e = etatMicro
            if etats.last != e { etats.append(e); print("ESSAI · état du micro : \(e)") }
            if e != "(rien)" && !e.hasPrefix("🎤") { break } // l'app annonce un échec du micro
            usleep(300_000)
        }
        photo(image)
        if let dernier = etats.last, dernier != "(rien)", !dernier.hasPrefix("🎤") {
            XCTFail("le micro n'a pas écouté jusqu'au bout : « \(dernier) »")
            return nil
        }
        attendreRepliques(n, 60)
        XCTAssertNil(erreurAffichee, "le tuteur a répondu par une erreur")
        return etats
    }

    /// Un micro vient d'être touché : attend dix secondes au plus l'invite du micro du serveur
    /// (« parle, puis retouche le micro pour envoyer ») et rend le dernier état lu.
    private func attendreMicroDuServeur() -> String {
        var etat = "(rien)"
        let fin = Date().addingTimeInterval(10)
        while Date() < fin {
            let e = etatMicro
            if e != etat { etat = e; print("ESSAI · état du micro : \(e)") }
            if e.contains("retouche le micro") || e.localizedCaseInsensitiveContains("indisponible") { break }
            usleep(300_000)
        }
        return etat
    }

    private func textes(avec mot: String) -> XCUIElementQuery {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", mot))
    }

    /// Ouvre une conversation, attend la première réplique du tuteur, touche le micro et accorde
    /// les autorisations demandées.
    private func ouvrirMicro(image: String) {
        toucher("🎙️ Commencer la conversation", "le bouton de conversation")
        attendre(app.textFields.firstMatch, "le champ de saisie")
        attendreRepliques(1)
        toucher("🎤", "le micro")
        for _ in 0..<3 {
            let alerte = accueil.alerts.firstMatch
            guard alerte.waitForExistence(timeout: 4) else { break }
            photo(image)
            let oui = alerte.buttons.matching(NSPredicate(format:
                "label IN {'Autoriser', 'OK', 'Allow', 'Autoriser lorsque l’app est active'}")).firstMatch
            XCTAssertTrue(oui.exists, "bouton d'accord introuvable dans : \(alerte.debugDescription)")
            oui.tap()
        }
    }

    private func essaiMicro(images: [String]) {
        ouvrirMicro(image: images[0])
        // Personne ne parle : l'écoute doit s'ouvrir, puis se refermer en le disant. On note la
        // suite des états affichés, à lire dans le journal (lignes « ESSAI · »).
        var etats: [String] = []
        let fin = Date().addingTimeInterval(14)
        var vue = false
        while Date() < fin {
            let e = etatMicro
            if etats.last != e { etats.append(e); print("ESSAI · état du micro : \(e)") }
            if !vue && e.hasPrefix("🎤") { vue = true; photo(images[1]) }
            usleep(400_000)
        }
        photo(images[2])
        XCTAssertEqual(app.state, .runningForeground, "l'app n'est plus au premier plan après le micro")
        // L'autorisation accordée, l'écoute a pu s'ouvrir et se refermer avant le premier relevé :
        // « rien entendu » prouve alors qu'elle a eu lieu. Tout autre message est un échec.
        let dernier = etats.last ?? ""
        XCTAssertTrue(vue || dernier.contains("rien entendu"),
            "l'écoute ne s'est pas ouverte : l'écran affiche « \(dernier) »")
        XCTAssertFalse(etats.last?.hasPrefix("🎤 Je t'écoute") ?? false,
            "l'écoute s'est refermée sans rien dire : l'écran affiche toujours « \(etats.last ?? "") »")
    }

    /// La ligne d'état sous la conversation, telle que l'élève la lit ; « (rien) » si elle est vide.
    /// Lue en une seule prise : entre « elle existe » et « son texte », la ligne peut s'effacer,
    /// et l'essai échouait alors sur sa propre lecture (iPad, 26/12/2026).
    private var etatMicro: String {
        let e = app.staticTexts.matching(NSPredicate(format:
            "label BEGINSWITH '🎤 Je t' OR label BEGINSWITH '🎤 «' OR label CONTAINS[c] 'entendu' " +
            "OR label CONTAINS[c] 'micro' OR label CONTAINS[c] 'reconnaissance' OR label CONTAINS[c] 'écris ta réponse' " +
            "OR label CONTAINS[c] 'transcription' OR label CONTAINS[c] 'serveur vocal'")).firstMatch
        return (try? e.snapshot())?.label ?? "(rien)"
    }
}
