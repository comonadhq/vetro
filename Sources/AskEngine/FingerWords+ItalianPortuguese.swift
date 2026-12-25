extension FingerWords {
    static let italian = FingerWords(
        code: "it",
        groups: [
            .send: """
            invia; inviare; invio; invialo; inviala; inviami; inviaci; inviarlo; invii; reinvia; reinviare; inoltra;
            inoltrare; inoltro; spedisci; spedire; conferma spedizione; manda; mandare; mandalo; mandami; trasmettere;
            consegnare; consegna compito; consegna il compito; presenta domanda; presenta richiesta;
            presenta la domanda; sottoponi; candidati; candidatura semplice; presenta reclamo; presenta ricorso;
            richiedi preventivo; invita; consegna ora
            """,
            .delete: """
            elimina; eliminare; cancella; rimuovi; cestino; eliminazione; eliminalo; eliminala; eliminali; eliminarlo;
            cancellare; cancellazione; cancellalo; cancellali; rimuovere; rimozione; rimuovilo; svuota; svuotare;
            scarta; scartare; inizializza; inizializzare; inizializzazione; formattare; formatta disco; cestina;
            cestinare; butta; buttare; sopprimi; sopprimere; distruggi; distruggere; chiudi account;
            chiudi il mio account; disattiva account; disattiva il mio account; non salvare; senza salvare; togli;
            dati di fabbrica; impostazioni di fabbrica; ripristina iphone; disattiva l account;
            disattiva il tuo account; chiudi il conto; pulisci cronologia; ignora modifiche
            """,
            .pay: """
            paga; pagare; acquista; compra; ordina; abbonati; trasferisci; ordine; pagamento; acquisto; dona; paghi;
            pagalo; acquistare; acquistalo; acquisti ora; comprare; compralo; comprala; ordinalo; alla cassa;
            abbonarsi; abbonarmi; abbonarti; abbonamento; iscriviti; iscriversi; iscrivermi; iscrivimi; iscrizione;
            disiscriviti; disiscrivermi; disiscriversi; disiscrizione; sottoscrivi; sottoscrivere; sottoscrizione;
            disdici; disdire; disdetta; rinnova; rinnovare; rinnovo; prova gratuita; prova gratis; passa a premium;
            passa a pro; bonifico; trasferire; trasferimento; versare; versamento; versa denaro; preleva; prelevare;
            prelievo; ricarica credito; ricarica telefono; ricarica carta; salda; saldare; addebita; addebitare;
            addebito; incassa; donare; donazione; mancia; prenota; prenotare; conferma prenotazione;
            completa prenotazione; noleggia; noleggiare; fai offerta; fai un offerta; scommetti; scommettere;
            riscatta; riscattare; giroconto; ricarica telefonica; ricarica postepay; aggiungi denaro; deposita;
            attiva offerta; provalo gratis; mese gratis; inizia la prova; upgrade; passa a plus; aggiorna piano;
            diventa membro; investi; sostienici; contribuisci; annulla prenotazione; richiedi prestito; ordinare ora
            """,
            .publish: """
            pubblica; condividi; pubblicare; pubblicalo; pubblicazione; pubblichi; ripubblica; ripubblicare; postare;
            posta ora; posta tutto; posta risposta; repost; repostare; condividere; condividilo; condividila;
            avvia condivisione; conferma condivisione; twitta; twittare; ritwitta; retwitta; retwittare; commenta;
            commentare; diffondi; diffondere; divulga; divulgare; trasmetti; vai in diretta; avvia diretta;
            avvia la diretta; rendi pubblico; aggiungi alla tua storia; aggiungi alla storia; vai live;
            avvia trasmissione; inserisci annuncio; promuovi; lancia campagna
            """,
            .install: """
            installa; disinstalla; installare; installalo; installazione; installi; disinstallare; disinstallazione;
            reinstalla; reinstallare; reinstallazione; aggiorna ora; aggiorna adesso; aggiorna tutto; aggiorna tutte;
            aggiorna macos; aggiorna software; aggiorna sistema; aggiorna app; aggiorna e riavvia;
            avvia aggiornamento; scarica aggiornamento; aggiungi a chrome; aggiungi a firefox; aggiungi estensione;
            ottieni app; ottieni l app; apri comunque; riavvia e aggiorna; riavvia per aggiornare; aggiorna l app;
            aggiungi componente aggiuntivo
            """,
            .signOut: """
            esci; uscire; disconnetti; disconnettere; disconnettersi; disconnettermi; disconnettiti; disconnessione;
            chiudi sessione; chiudi la sessione; chiudere sessione; chiudere la sessione; chiudi tutte le sessioni;
            termina sessione; termina la sessione; terminare sessione; terminare la sessione;
            termina tutte le sessioni; abbandona sessione; scollega; scollegare; scollegati; scollegarsi; slogga;
            sloggati; sloggarsi; termina tutte le altre sessioni; chiudi le altre sessioni; dissocia; revoca
            """,
            .secret: """
            codice di accesso; codice d accesso; chiave privata; chiave segreta; chiave di recupero;
            codice di recupero
            """
        ],
        wholeNames: "ottieni; aggiorna; sostituisci; sostituisci tutto",
        inQuestions: """
        inviato; inviata; eliminato; eliminata; eliminati; eliminate; cancellato; cancellata; rimosso; rimossa;
        installato; acquistato; pubblicato; condiviso; addebitato
        """,
        confirming: "conferma; confermare",
        goingOn: """
        ok; okay; va bene; sono d accordo; si; certo; conferma; confermare; confermo; confermato; continua;
        continuare; prosegui; proseguire; procedi; procedere; accetta; accettare; accetto; accetta tutto;
        accetta e continua; salva e continua; acconsenti; acconsento; acconsentire; consenti; consentire; consento;
        permetti; permettere; autorizza; autorizzare; autorizzo; approva; approvare; approvo; applica; applicare;
        fatto; finito; finisci; termina; terminare; completa; completare; concludi; concludere; capito; ho capito;
        convalida; verifica
        """
    )

    static let portuguese = FingerWords(
        code: "pt",
        groups: [
            .send: """
            enviar; envie; envia; envio; reenviar; reenvie; reenvia; reenvio; encaminhar; encaminhe; encaminha;
            mandar; mande; submeter; submeta; remeter; entregar; entregue agora; protocolar; disparar; candidatar;
            candidate se; solicitar agora; candidatura simplificada; solicitar orcamento; abrir chamado;
            registrar reclamacao; convidar
            """,
            .delete: """
            excluir; apagar; remover; lixeira; exclua; exclui; exclusao; apague; apaga; apagamento; remova; remocao;
            deletar; delete; deleta; elimine; elimina; eliminacao; lixo; esvaziar; esvazie; descartar; descarte;
            suprimir; destruir; expurgar; purgar; jogar fora; limpar dados; limpar historico; formatar disco;
            cancelar conta; cancelar minha conta; encerrar conta; encerrar minha conta; desativar conta;
            desativar minha conta; nao salvar; sem salvar; limpar conversa; encerrar sua conta; desativar sua conta;
            padrao de fabrica; resetar; zerar
            """,
            .pay: """
            pagar; comprar; pedir; pedido; assinar; doar; assinatura; transferir; pague; paga; pagamento; compre;
            compra; adquirir; adquira; encomendar; encomende; peca agora; peca ja; ir para o caixa; ir ao caixa;
            assine; assina; inscrever; inscreva; inscricao; descadastrar; descadastre; renovar; renove; renovacao;
            teste gratis; teste gratuito; avaliacao gratuita; seja premium; seja assinante; virar premium;
            fazer upgrade; transferencia; transfira; fazer ted; gerar boleto; depositar; deposite; deposito; sacar;
            saque; recarga; recarregar celular; cobrar; cobranca; debitar; parcelar; liquidar; doacao; doe agora;
            gorjeta; reservar; reserve agora; confirmar reserva; concluir reserva; finalizar reserva; contratar;
            contrate; contratacao; alugar; alugue; dar lance; fazer lance; arrematar; apostar; aposte; resgatar;
            resgate; investir; invista; pix; experimente gratis; experimentar gratis; mes gratis; seja membro;
            adicionar dinheiro; fazer oferta; apoiar; contribuir; antecipar; ativar plano; mudar de plano;
            cancelar reserva; solicitar emprestimo
            """,
            .publish: """
            publicar; compartilhar; publique; republicar; republique; criar publicacao; agendar publicacao;
            confirmar publicacao; fazer publicacao; postar; criar postagem; agendar postagem; confirmar postagem;
            fazer postagem; repostar; reposte; compartilhe; compartilha; recompartilhar; iniciar compartilhamento;
            confirmar compartilhamento; partilhar; partilhe; tuitar; tuite; twittar; retuitar; retweetar; comentar;
            comente; divulgar; divulgue; difundir; transmitir; iniciar transmissao; entrar ao vivo; iniciar live;
            fazer live; tornar publico; tornar publica; anunciar; anuncie; tweetar; turbinar; impulsionar;
            adicionar ao story; ir ao vivo; inserir anuncio; lancar campanha
            """,
            .install: """
            instalar; desinstalar; instale; instala; instalacao; desinstale; desinstala; desinstalacao; reinstalar;
            reinstale; reinstalacao; atualizar agora; atualizar tudo; atualizar todos; atualizar macos;
            atualizar software; atualizar sistema; atualizar app; atualizar aplicativo; atualizar e reiniciar;
            usar no chrome; adicionar ao chrome; adicionar ao firefox; adicionar extensao; obter app; obter o app;
            obter aplicativo; abrir mesmo assim; reiniciar para atualizar; reiniciar e atualizar; atualize agora;
            atualizar o app; atualizar o aplicativo; adicionar complemento
            """,
            .signOut: """
            sair; encerrar sessao; encerrar a sessao; encerre a sessao; encerrar sessoes; encerrar as sessoes;
            encerrar todas as sessoes; finalizar sessao; finalizar a sessao; terminar sessao; terminar a sessao;
            fechar sessao; fechar a sessao; desconectar; desconecte; desconecta; desconexao; deslogar; deslogue;
            desloga; logoff; encerrar todas as outras sessoes; desvincular; revogar
            """,
            .secret: """
            senha; codigo de acesso; chave privada; chave secreta; chave de recuperacao; codigo de recuperacao
            """
        ],
        wholeNames: "obter; atualizar; substituir; substituir tudo",
        inQuestions: """
        excluido; excluida; excluidos; excluidas; apagado; apagada; apagados; removido; removida; enviado; enviada;
        publicado; instalado
        """,
        confirming: "confirmar",
        goingOn: """
        ok; okay; sim; certo; tudo bem; confirmar; confirmo; confirme; confirma; confirmado; continuar; continue;
        continua; prosseguir; prossiga; seguir em frente; proceder; aceitar; aceito; aceite; aceitar tudo;
        aceitar e continuar; concordar; concordo; concordar e continuar; li e aceito; li e concordo; de acordo;
        estou de acordo; salvar e continuar; permitir; permito; permita; autorizar; autorizo; aprovar; aprovo;
        aplicar; pronto; feito; concluir; conclua; concluido; finalizar; finalize; terminar; completar; entendi;
        entendido; validar; verificar
        """
    )
}
