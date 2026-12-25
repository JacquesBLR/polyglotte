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

    private func essaiMicro(images: [String]) {
        toucher("🎙️ Commencer la conversation", "le bouton de conversation")
        attendre(app.textFields.firstMatch, "le champ de saisie")
        attendreRepliques(1)
        toucher("🎤", "le micro")
        for _ in 0..<3 {
            let alerte = accueil.alerts.firstMatch
            guard alerte.waitForExistence(timeout: 4) else { break }
            photo(images[0])
            let oui = alerte.buttons.matching(NSPredicate(format:
                "label IN {'Autoriser', 'OK', 'Allow', 'Autoriser lorsque l’app est active'}")).firstMatch
            XCTAssertTrue(oui.exists, "bouton d'accord introuvable dans : \(alerte.debugDescription)")
            oui.tap()
        }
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
        XCTAssertFalse(etats.last?.hasPrefix("🎤 Je t'écoute") ?? false,
            "l'écoute s'est refermée sans rien dire : l'écran affiche toujours « \(etats.last ?? "") »")
    }

    /// La ligne d'état sous la conversation, telle que l'élève la lit ; « (rien) » si elle est vide.
    private var etatMicro: String {
        let e = app.staticTexts.matching(NSPredicate(format:
            "label BEGINSWITH '🎤 Je t' OR label BEGINSWITH '🎤 «' OR label CONTAINS[c] 'entendu' " +
            "OR label CONTAINS[c] 'micro' OR label CONTAINS[c] 'reconnaissance' OR label CONTAINS[c] 'écris ta réponse'")).firstMatch
        return e.exists ? e.label : "(rien)"
    }
}
