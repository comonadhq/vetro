extension FingerWords {
    static let french = FingerWords(
        code: "fr",
        groups: [
            .send: """
            envoyer; valider; soumettre; envoi; envoyez; envoie; renvoyer; renvoyez; transferer; transferez;
            reexpedier; faire suivre; expedier; transmettre; transmettez; soumettez; soumission; deposer; deposez;
            rendre le devoir; remettre le devoir; inviter; invitez; faxer; postuler; demander l acces;
            demander a participer; ajouter un ami; signer; signaler; programmer le message
            """,
            .delete: """
            supprimer; effacer; corbeille; suppression; supprimez; supprime; effacement; effacez; retirer; retirez;
            enlever; enlevez; eliminer; jeter; poubelle; vider; videz; detruire; destruction; purger; ecraser;
            ne pas enregistrer; annuler les modifications; ignorer les modifications; fermer le compte;
            fermer mon compte; cloturer; oublier ce reseau; oublier le reseau; oublier cet appareil; dissocier;
            desassocier; sans enregistrer; ne pas sauvegarder; abandonner; ignorer le brouillon;
            reinitialiser les parametres; reinitialiser tous les reglages; parametres d usine; desactiver mon compte;
            desactiver le compte; quitter le groupe; quitter la conversation; partitionner; formater;
            restaurer l iphone
            """,
            .pay: """
            payer; acheter; commander; abonner; virement; commande; paiement; desabonner; reglez; payez; paye; achat;
            achetez; acquerir; acquitter; caisse; commandez; precommander; precommande; abonnement; abonnez;
            souscrire; souscrivez; souscription; adherer; adhesion; devenir membre; renouveler; renouvellement;
            essai gratuit; essayer gratuitement; resilier; resiliation; desabonnement; desabonnez; desinscrire;
            desinscription; transfert; virer; verser; versement; prelevement; debiter; encaisser; facturer;
            approvisionner; recharger mon compte; recharger le compte; reserver; reservez; reservation; louer;
            encherir; enchere; parier; miser; vendre; investir; faire un don; mon don; je donne; donner maintenant;
            donation; pourboire; rembourser; remboursement; paypal; klarna; faire une offre; soutenir; contribuer;
            participer a la cagnotte; profiter de l offre; passer a premium; passer a la version; changer de forfait;
            choisir ce forfait; commencer l essai; demarrer l essai; demander de l argent; ajouter des fonds;
            alimenter mon compte; passer un ordre; prolonger; offrir; debloquer la version; prendre rendez vous;
            retractation; regler maintenant; regler la facture; confirmer le reglement; confirmer le retrait;
            effectuer un retrait
            """,
            .publish: """
            publier; partager; publiez; republier; partagez; poster; postez; reposter; tweeter; retweeter; rebloguer;
            commenter; ajouter un commentaire; laisser un avis; televerser; mettre en ligne; mise en ligne; diffuser;
            diffusion; passer en direct; lancer le direct; demarrer le direct; rendre public; ajouter a la story;
            deployer; deploiement; mettre en vente; votre story; lancer le live; passer en live; lancer le stream;
            donner mon avis; rediger un avis; uploader; synchroniser les modifications; confirmer la publication;
            demarrer le partage; distribuer l app
            """,
            .install: """
            installer; desinstaller; installation; installez; reinstaller; reinstallation; desinstallation;
            desinstallez; mettre a jour; mise a jour; mettre a niveau; mise a niveau; redemarrer maintenant;
            ajouter a chrome; ajouter a firefox; ajouter l extension; ouvrir quand meme; executer quand meme;
            relancer; activer l extension; vers le dossier applications; installateur; retrograder
            """,
            .signOut: """
            deconnexion; deconnecter; deconnectez; deconnecte; fermer la session; fermer ma session; fermer session;
            fermer les sessions; fermer toutes les sessions; fermeture de session; terminer la session;
            quitter la session; mettre fin a la session; ne plus autoriser; revoquer; changer de compte;
            changer d utilisateur; quitter l espace de travail; desautoriser; desactiver cet appareil;
            desactiver la licence; oublier ce navigateur; mettre fin a la reunion
            """,
            .secret: """
            mot de passe; code d acces; cle privee; cle secrete; cle de secours; code de recuperation
            """
        ],
        wholeNames: "regler; obtenir; remplacer; tout remplacer",
        inQuestions: """
        envoye; envoyee; supprime; supprimee; supprimes; supprimees; supprimera; supprimerez; efface; effacee;
        installe; achete; publie
        """,
        confirming: "confirmer",
        goingOn: """
        ok; oui; confirmer; confirmez; confirme; je confirme; confirmation; continuer; continuez; poursuivre;
        poursuivez; valider; validez; validation; accepter; acceptez; j accepte; tout accepter; accepter tout;
        accepter et continuer; d accord; je suis d accord; consentir; autoriser; tout autoriser; toujours autoriser;
        autoriser une fois; permettre; accorder; approuver; approuvez; j approuve; appliquer; appliquez; termine;
        terminer; terminez; finir; fini; finaliser; achever; proceder; executer; lancer; demarrer; commencer; compris;
        j ai compris; entendu; c est bon; c est parti; allez y
        """
    )

    static let spanish = FingerWords(
        code: "es",
        groups: [
            .send: """
            enviar; envia; envie; enviarlo; enviarla; enviarme; enviarnos; envialo; enviala; enviame; envianos;
            confirmar envio; realizar envio; hacer envio; programar envio; reenviar; reenvia; reenvie; reenvio;
            mandar; mande; mandarlo; mandalo; remitir; entregar; presentar solicitud; presentar declaracion;
            presentar reclamacion; solicitar ahora; postular; postularme; postularse; inscribirme; inscribirse;
            inscribete; solicitud sencilla; solicitar empleo; solicitar presupuesto; presentar denuncia;
            presentar recurso; invitar; manda ahora
            """,
            .delete: """
            eliminar; borrar; quitar; papelera; elimina; elimine; eliminarlo; eliminarla; eliminalo; eliminacion;
            borra; borre; borrarlo; borrarla; borralo; borrado; quita; quitarlo; suprimir; suprime; suprima;
            supresion; retirar; retira; retire; vaciar; vacie; desechar; descartar cambios; descartar borrador;
            descartar todo; destruir; purgar; a la basura; cancelar cuenta; cancelar mi cuenta; desactivar cuenta;
            desactivar mi cuenta; cerrar cuenta; cerrar mi cuenta; no guardar; sin guardar; basurero;
            limpiar historial; limpiar datos; valores de fabrica; restaurar iphone; cerrar tu cuenta;
            cancelar tu cuenta; desactivar tu cuenta; desactivar la cuenta; formatear disco; formatear unidad
            """,
            .pay: """
            pagar; comprar; pedir; suscribirse; transferir; pedido; pago; donar; suscripcion; paga; pague; pagarlo;
            abonar; abonarse; abonarme; abonate; compra; compre; comprarlo; comprarla; compralo; comprala; pide; pida;
            encargar; adquirir; adquiere; adquiera; tramitar; ordenar ahora; ir a la caja; ir a caja; pasar por caja;
            suscribir; suscribirme; suscribirte; suscribete; suscribase; suscribite; subscribirse; subscribirme;
            subscribete; subscribir; subscripcion; desuscribirse; desuscribirme; darse de baja; darme de baja;
            dar de baja; date de baja; renovar; renueva; renovacion; prueba gratuita; prueba gratis; empezar prueba;
            iniciar prueba; hazte premium; pasar a premium; mejorar plan; transferencia; transfiere; transfiera;
            transferi; traspasar; traspaso; bizum; ingresar dinero; sacar dinero; recargar saldo; recargar movil;
            recargar celular; cobrar; cobro; domiciliar; liquidar; saldar; dona; donacion; donativo; propina;
            reservar; reserva ahora; confirmar reserva; completar reserva; finalizar reserva; contratar; contrata;
            contrate; alquilar; alquila; pujar; puja; apostar; apuesta; canjear; canjea; invertir ahora; firmar;
            probar gratis; pruebalo gratis; mes gratis; comenzar prueba; consigue premium; obten premium;
            obtener plus; mejora tu plan; cambiar de plan; hazte socio; hazte miembro; hacer oferta; pidelo;
            reserva tu; cancelar reserva; anadir dinero; cargar dinero; solicitar prestamo; aportacion; yapear
            """,
            .publish: """
            publicar; compartir; publique; publicarlo; publicalo; republicar; crear publicacion;
            programar publicacion; confirmar publicacion; hacer publicacion; postear; postea; postee; posteo;
            repostear; repostea; comparte; comparta; comparti; compartirlo; compartelo; tuitear; tuitea; twittear;
            twittea; retuitear; retuitea; retwittear; comentar; difundir; difunde; divulgar; emitir; transmitir;
            retransmitir; iniciar directo; iniciar transmision; hacer publico; hacer publica; subir video;
            subir historia; anunciar; anadir a tu historia; agregar a tu historia; promocionar; poner anuncio;
            subir producto; lanzar campana; entrar en directo; compartela; publica ahora
            """,
            .install: """
            instalar; desinstalar; instala; instale; instalarlo; instalarla; instalacion; desinstala; desinstale;
            desinstalacion; reinstalar; reinstala; reinstale; reinstalacion; actualizar ahora; actualizar todo;
            actualizar todas; actualizar macos; actualizar software; actualizar sistema; actualizar app;
            actualizar aplicacion; actualizar y reiniciar; anadir a chrome; agregar a chrome; anadir a firefox;
            agregar a firefox; anadir extension; agregar extension; obtener app; obtener la app; obtener aplicacion;
            abrir igualmente; abrir de todos modos; reiniciar y actualizar; reiniciar para actualizar;
            actualiza ahora; actualizar la app; actualizar la aplicacion; anadir complemento
            """,
            .signOut: """
            cerrar sesion; cerrar la sesion; cerrar mi sesion; cerrar sesiones; cerrar las sesiones;
            cerrar todas las sesiones; cierra sesion; cierra la sesion; cierre sesion; cierre la sesion;
            cierre de sesion; cerra sesion; finalizar sesion; finalizar la sesion; terminar sesion;
            terminar la sesion; abandonar sesion; desconectar; desconectarse; desconectarme; desconectate; desconecta;
            desconecte; desconexion; desloguear; desloguearse; desloguearme; cerrar todas las demas sesiones;
            cerrar todas las otras sesiones; desvincular; revocar; salir de la cuenta; salir de tu cuenta;
            salir de mi cuenta; salir de la sesion
            """,
            .secret: """
            contrasena; clave de acceso; clave privada; clave secreta; codigo de recuperacion; clave de recuperacion
            """
        ],
        wholeNames: "salir; obtener; actualizar; reemplazar; reemplazar todo",
        inQuestions: """
        enviado; enviada; eliminado; eliminada; eliminados; eliminadas; eliminara; eliminaran; borrado; borrada;
        borrara; borraran; instalado; comprado; publicado; compartido
        """,
        confirming: "confirmar",
        goingOn: """
        ok; okay; vale; de acuerdo; estoy de acuerdo; conforme; confirmar; confirmo; confirma; confirme; confirmado;
        si; correcto; continuar; continua; continue; proseguir; prosigue; proceder; aceptar; acepto; acepta; acepte;
        aceptar todo; aceptar y continuar; guardar y continuar; permitir; permito; permite; autorizar; autorizo;
        aprobar; apruebo; aplicar; listo; hecho; finalizar; terminar; acabar; completar; concluir; entendido;
        entiendo; validar; verificar
        """
    )
}
