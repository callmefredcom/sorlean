# L'IA dans l'ERP : lire, changer, ne jamais toucher

Un ERP avec IA, c'est un système de gestion où un modèle de langage répond aux questions sur l'entreprise en langage courant, construit des tableaux de bord et des rapports, lit les factures en brouillons et fait travailler des agents. C'est utile si l'IA lit avec les mêmes droits que les personnes et ne change rien qu'une personne n'ait approuvé. Ce guide s'adresse au dirigeant ou au responsable financier d'une entreprise de 20 à 50 personnes qui entend parler d'« ERP IA » et veut savoir ce qui est réel, ce qui est risqué et ce qu'il faut exiger.

## ERP IA ou ERP avec de l'IA ?

On vous vendra l'un ou l'autre. Un « ERP IA » met l'assistant au premier plan, un « ERP avec IA » ajoute des fonctions d'IA à un logiciel existant. L'étiquette compte moins qu'une seule question : **où vivent les règles ?** Si elles vivent dans les consignes données à l'IA, elles tiennent tant que l'IA les suit. Si elles vivent dans la base de données par laquelle l'IA doit passer, elles tiennent pour chaque personne, chaque écran et chaque agent, à chaque fois.

## Ce que l'IA fait bien aujourd'hui dans un ERP

- **Le reporting ERP.** « Chiffre d'affaires par mois cette année », « Quels clients nous doivent le plus ? » : la réponse vient des données à jour en quelques secondes, là où il fallait un export, un tableur et un après-midi.
- **Les tableaux de bord IA.** Les réponses utiles chaque lundi deviennent des cartes sur un tableau de bord qui se met à jour seul, avec des filtres (période, client, entrepôt).
- **Les rapports automatisés et les alertes.** Le même tableau dans la boîte de chaque responsable chaque semaine, et un message dans le canal de la comptabilité quand les factures en retard dépassent un seuil.
- **La lecture de documents.** Une facture fournisseur ou un ticket devient un brouillon que quelqu'un vérifie.
- **Les brouillons.** Un workflow à partir d'une phrase, une proposition d'achat pour les produits qui vont manquer.

## Les outils de reporting IA : ce qui fait la différence

1. **On voit la requête.** Une réponse est une requête SQL lisible, pas un chiffre à croire sur parole.
2. **Elle tourne avec les droits de celui qui demande,** imposés par la base de données et non par une consigne au modèle.
3. **Une personne peut valider une réponse une fois,** qui devient le chiffre officiel et sert d'exemple ensuite.
4. **Les mots veulent dire la même chose pour tous.** Le « chiffre d'affaires » est défini une fois et l'IA applique la définition.
5. **Les rapports planifiés respectent le destinataire.** Celui que la direction programme pour l'équipe commerciale contient les lignes de chaque commercial, pas celles de la direction.
6. **Rien n'est copié ailleurs.** L'outil lit le système là où il est.

[Insights](/docs/insights), dans SORlean, repose sur ces six points : chaque question devient une requête en lecture seule exécutée avec la sécurité au niveau des lignes de celui qui demande, validée par ceux qui conçoivent le domaine, épinglée à des tableaux et envoyée par e-mail, Slack, Discord ou en tâche, chaque fois avec les droits du destinataire.

## Copilotes et agents

Un copilote aide une personne qui reste aux commandes : il répond, rédige, suggère. Un agent agit seul dans des limites : il crée le brouillon, relance la facture. Le risque change avec lui. Les actes qui engagent l'entreprise (approuver, payer, comptabiliser, signer) doivent rester à une personne nommée, et le système doit l'imposer au lieu d'espérer que l'IA s'en souvienne.

## Les risques, en clair

- **Des données de base en désordre** donnent des réponses fausses mais assurées. Le premier projet d'IA, c'est des données propres.
- **Des chiffres inventés.** Le remède : faire écrire une requête qui s'exécute sur vos données, et la montrer.
- **Le rayon d'action.** Un agent qui peut écrire fait mille changements le temps qu'une personne en fasse un : droits étroits, brouillons, approbations humaines et journal d'audit.
- **Des données qui sortent.** Chaque outil qui copie les données de l'ERP est un endroit de plus à protéger.

## Ce que fait SORlean

SORlean est un système de référence open source dont les règles vivent dans PostgreSQL. L'[assistant](/docs/assistant) écrit une seule requête `SELECT` en lecture seule, exécutée avec vos droits, et montre le SQL. [Insights](/docs/insights) garde les questions, les fait valider, les assemble en tableaux de bord filtrables, les envoie selon un calendrier et surveille les chiffres. Un tableau peut être [intégré dans un portail client](/docs/insights-embed), en lecture seule, avec le client verrouillé par la base de données. Les agents se connectent par le [serveur MCP](/docs/mcp) avec une clé limitée et une personne responsable. Pas de licence par utilisateur, et rien n'est copié.

:::faq
### Comment utiliser l'IA dans un ERP ?

Pour poser des questions sur l'entreprise en langage courant, en faire des tableaux de bord et des rapports automatisés, recevoir des alertes, lire les factures en brouillons et confier des tâches routinières à des agents aux droits limités. Approuver, payer, comptabiliser et signer restent l'affaire des personnes.

### ChatGPT fonctionne-t-il avec un ERP ?

Oui, par une intégration qui lui donne une clé aux droits limités. SORlean fournit un serveur MCP auquel ChatGPT, Claude et d'autres se connectent ; chaque question devient une requête en lecture seule exécutée avec les droits de cette clé.

### L'IA va-t-elle remplacer l'ERP ?

Non. Elle change la façon d'utiliser l'ERP et automatise le travail autour, mais le registre de l'entreprise et ses règles restent indispensables. L'IA en a même davantage besoin.

### Est-il sûr de laisser l'IA lire nos chiffres ?

Oui, si ses requêtes s'exécutent avec les droits de celui qui demande, en lecture seule, dans la base de données, et si le modèle ne reçoit que le résultat à résumer. Demandez à voir la requête et à comparer les réponses de deux utilisateurs.

### Combien coûte l'IA dans SORlean ?

Le logiciel est gratuit ; l'IA ne coûte que ses appels au modèle, affichés un par un. Les rapports, tableaux, envois et alertes exécutent du SQL, pas le modèle.
:::

## Sources

- SORlean, [Tableaux de bord IA et rapports automatisés](/docs/insights) (en anglais), décembre 2026
- SORlean, [L'IA dans l'ERP](/guides/ai-in-erp), la version anglaise de ce guide

Une erreur ? Dites-le-nous sur la [page de contact](/fr/contact) et nous corrigerons la page et sa date.
