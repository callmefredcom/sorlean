# SORlean pour les bureaux de conseil, les agences et les bureaux d'études

Une société de services vend du temps et des résultats, et son problème est généralement que le temps, les promesses et les factures vivent à trois endroits différents. Cette page suit une journée de travail sur la démo en direct, Northwind Trading, dont l'activité de conseil et d'installation mène des projets, des jalons et des feuilles de temps à côté de ses ventes : prospects et devis, projets, heures, facturation depuis le temps et les jalons, notes de frais et comptabilité. À la fin, vous saurez ce qui fonctionne aujourd'hui, ce que vous ajouteriez, où sont les limites, y compris que la paie est hors périmètre, et ce que cela coûterait.

## L'entreprise

Imaginez une société de vingt à quarante personnes : des consultants, des ingénieurs ou des créatifs, deux ou trois associés qui vendent aussi, une office manager qui fait la facturation, et un comptable externe. Le chiffre d'affaires vient de quelques dizaines de clients par an, certains sur des projets à prix fixe avec des jalons, d'autres facturés à l'heure, d'autres encore sur un forfait mensuel. La société de la démo n'est pas un pur bureau de conseil, mais son activité de conseil fait exactement cela : une *Hybrid workplace study* (étude sur le travail hybride) pour un client, facturée comme une mission, un *HQ office fit-out* (aménagement d'un siège) pour un autre, avec des jalons et une vue sur le portail pour le client, et une *Showroom refurbishment* (rénovation du showroom) interne, que personne ne facture.

Ce qui fait mal, ce sont les fuites entre les morceaux. Les heures sont encodées dans un outil, parfois avec des semaines de retard, et la facture se construit depuis un tableur qui ne leur correspond pas tout à fait. Un jalon est atteint, mais la facture attend que quelqu'un y pense. Les notes de frais dorment dans un tiroir. Le pipeline est un document partagé que les associés mettent à jour avant la réunion du lundi. En fin d'année, le comptable demande quels projets ont gagné de l'argent, et personne ne peut répondre sans y passer un week-end.

## Une journée sur SORlean

La démo a un an d'historique et neuf personnes sous l'identité desquelles se connecter. Prenez la journée dans l'ordre où le travail se fait.

**Le matin : le pipeline.** Connectez-vous comme Sam Claes, commercial, et ouvrez [Prospects](/app/signin?as=sam&next=/app/r/crm/leads). Le tableau montre une colonne par étape, avec le chiffre d'affaires attendu et pondéré ; Sam voit ses propres prospects et ceux qui ne sont attribués à personne. Connectez-vous comme Maria Janssens, la responsable des ventes, et le même tableau montre ceux de toute l'équipe. Un prospect est converti en devis quand il est qualifié, et confirmer une commande qui lui est liée marque l'opportunité comme gagnée, si bien que le pipeline et le carnet de commandes ne divergent jamais. Les nouvelles demandes reçues par le site web de l'entreprise arrivent ici comme prospects, avec la campagne qui les a amenées.

**Rédiger la proposition.** Ouvrez [Devis et commandes](/app/signin?as=sue&next=/app/r/sales/sales_orders) comme Sue, qui est responsable de la *Hybrid workplace study*. Un devis de services porte des lignes de prestations tarifées depuis la liste de prix, et un produit de type service peut être réglé pour créer un projet ou des tâches à la confirmation de la commande, si bien que le travail est prêt dès que le client dit oui. Des modèles de devis conservent les offres standard de la société. Confirmer un devis le verrouille : les lignes sont ce que le client a accepté, et un changement passe par une commande annulée et une commande corrigée, en gardant l'historique.

**À midi : les projets et les heures.** Ouvrez [Projets](/app/signin?as=sue&next=/app/r/project/projects). La vue en plan montre le projet, le jalon, la tâche et la sous-tâche dans un seul arbre, avec les heures cumulées, et le tableau des [Tâches](/app/r/project/tasks) a une colonne par étape, avec les filtres *Mine* (les miennes) et *Overdue* (en retard). Les heures sont encodées sur une tâche, au coût horaire du collaborateur, et deviennent des écritures analytiques sur le compte analytique du projet, si bien que le coût d'un projet est connu au fur et à mesure que les heures arrivent. Pour une prestation vendue sur feuilles de temps, chaque heure encodée augmente la quantité livrée de la ligne de commande ; pour une prestation vendue sur jalons, atteindre un jalon livre sa part de la ligne. Dans les deux cas, la facture est créée depuis ce qui a été livré. Les trois projets de la démo sont suivis mais pas facturés à l'heure ; pour voir la facturation depuis le temps, créez votre propre société avec le [préréglage services](/app/setup?preset=services) et vendez une prestation sur feuilles de temps.

**L'après-midi : les notes de frais.** Connectez-vous comme Hana Wouters, la responsable RH, et ouvrez [Notes de frais](/app/signin?as=hana&next=/app/r/hr/expenses). Un collaborateur introduit une note de frais ; le responsable ou l'approbateur désigné l'approuve ou la refuse, et personne n'approuve la sienne. Une fois approuvée, la comptabilité la comptabilise comme une facture à payer au collaborateur, et la note de frais est marquée payée quand cette facture l'est. Northwind fait tourner un workflow *Expense approval* (approbation des notes de frais), si bien que l'approbation apparaît comme une tâche dans [Mon travail](/app/work) de l'approbateur. Déposez la photo d'un ticket sur l'assistant et il rédige la note de frais pour vous, à travers les mêmes règles.

**En fin de journée : les factures et la comptabilité.** Connectez-vous comme Alex Dubois, le comptable, et ouvrez [Factures](/app/signin?as=alex&next=/app/r/accounting/journal_entries). La vue *Money* (trésorerie) montre ce qui est ouvert, échu et récemment payé, avec une balance âgée. Une facture créée depuis une commande ne porte que les lignes de prestations ; les lignes de TVA, la créance et les totaux sont dérivés, et la comptabilisation lui donne son numéro. Les factures échues passent par des niveaux de rappel, avec lettres et frais, lors d'un traitement quotidien. Sur l'écran [Banque](/app/bank), les lignes d'extrait sont rapprochées des factures avec un score et une raison, et celles qui sont certaines se rapprochent d'elles-mêmes. La page [Finances](/app/finance) contient les états légaux, la déclaration TVA grille par grille et les balances âgées. Alex trouve aussi les tâches du workflow *Month-end close* (clôture mensuelle) qui l'attendent dans [Mon travail](/app/signin?as=alex&next=/app/work).

**La vue du client.** Le projet *HQ office fit-out* est visible pour son client. Une cliente du portail comme Margaret Holt chez Globex se connecte et voit [les commandes et les factures de sa société](/app/signin?as=globex&next=/app/r/sales/sales_orders), jamais vos coûts horaires ni les noms de vos collaborateurs : ces colonnes ne sont pas accordées à son rôle, si bien qu'aucun écran et aucune requête ne peut les lui montrer.

:::matrix Ce dont une société de services a besoin, et où en est SORlean aujourd'hui
Besoin | Aujourd'hui | Avec un ajout | Hors périmètre
Prospects, pipeline et conversion en devis | yes | no | no
Devis avec modèles et lignes de prestations | yes | no | no
Projets, jalons, tâches et dépendances | yes | no | no
Feuilles de temps au coût horaire du collaborateur | yes | no | no
Facturation depuis les heures ou les jalons atteints | yes | no | no
Notes de frais introduites, approuvées et payées | yes | no | no
Comptabilité en partie double, déclaration TVA, rappels, rapprochement bancaire | yes | no | no
Chiffre d'affaires reconnu sur la durée d'un contrat | partial | extension IFRS 15 | no
Tarifs journaliers propres à un client avec dégressifs | yes | no | no
Paie | no | no | yes
Transmettre la déclaration TVA ou une facture électronique | no | extension Peppol pour les factures électroniques | le portail fiscal fait le reste
:::

## Ce qui fonctionne aujourd'hui

Tout ce qui précède est dans le produit et testé de bout en bout : les contacts et les sociétés, les prospects et un pipeline, les devis et les commandes, les projets avec jalons, les tâches avec dépendances et feuilles de temps, la facturation depuis le temps et les jalons, les notes de frais de l'introduction au paiement, les collaborateurs, les contrats, les congés, les présences et le recrutement, et la comptabilité : partie double avec les états légaux de la Belgique, de la France, du Royaume-Uni, du Luxembourg et des Pays-Bas, déclarations TVA aux formats officiels, rappels de paiement, fichiers SEPA, fichiers de facture électronique, produits à reporter pour un forfait facturé d'avance, budgets et rapprochement bancaire. Les workflows enveloppent tout cela d'approbations et de tâches, et les quatre de la démo (approbation des grandes commandes, approbation des notes de frais, accueil d'un nouvel engagé, clôture mensuelle) sont des lignes que vous pouvez lire et copier.

Deux autres choses comptent dans une société qui vend de l'expertise. Ce qui est privé le reste : Hana voit chaque contrat de travail et les notes de salaire qui l'accompagnent ; Sam ne voit que le sien, bien que chaque note du système vive dans la même table. Et l'assistant IA répond aux questions depuis la comptabilité avec les droits de celui qui demande, si bien que « quels projets ont gagné de l'argent ce trimestre ? » reçoit la réponse d'un associé pour un associé, et une réponse plus restreinte pour un consultant. La liste complète des domaines est dans [les domaines métier](/docs/modules) (en anglais).

## Ce que vous ajouteriez

Les premières itérations d'une société de services portent généralement sur les personnes, les tarifs et la reconnaissance du chiffre d'affaires.

- **Un nouveau freelance est intégré dans l'ordre, avec des échéances.** Rassembler les documents, les faire confirmer par les RH, donner l'accès à la personne et prévenir le responsable : un workflow sans nouvelle table, dans [la recette d'accueil d'un freelance](/docs/recipes#build-a-contractor-onboarding-workflow).
- **Un client a ses propres tarifs journaliers avec des dégressifs.** Les listes de prix et les règles de prix le font aujourd'hui, sans toucher à la structure : [une règle de prix propre à un client](/docs/recipes#add-a-customer-specific-pricing-rule).
- **Les consultants ont besoin d'un écran sur téléphone qui ne fait qu'encoder du temps.** Une petite application sur l'action de feuille de temps, connectée avec une clé qui ne peut rien faire d'autre : [créer une application propre à un rôle](/docs/recipes#create-a-role-specific-application).
- **Les contrats à prix fixe doivent être reconnus au fur et à mesure du travail, pas à la facturation.** L'[extension IFRS 15](/docs/ext-ifrs15) ajoute les contrats, les obligations de prestation et les calendriers de reconnaissance par-dessus la comptabilité ; l'[extension RGPD](/docs/ext-gdpr) ajoute un registre des traitements et le consentement pour les données personnelles qu'une société détient sur le personnel de ses clients.

## Les limites

Pour une société de services, voici les points de la [page des limites](/docs/limitations) qui comptent le plus. Il n'y a pas de paie : les salaires sont calculés par votre secrétariat social, et le résultat est comptabilisé dans le grand livre. Les règles d'heures supplémentaires sont simplifiées et le report des congés n'est pas exécuté. Les déclarations TVA, les fichiers SEPA et les factures électroniques sont produits pour que vous les transmettiez. Les traductions des noms de produits sont enregistrées mais pas affichées dans les listes. La localisation existe pour cinq pays, et un comptable devrait relire le pack avant que vous y teniez vos comptes légaux. Les projets de la démo ne sont pas facturés à l'heure, si bien que la facturation depuis le temps s'essaie sur une société à vous plutôt que sur Northwind. Et SORlean n'est pas un service hébergé : vous le faites tourner, ou votre intégrateur le fait pour vous.

## Ce que ça coûterait

Le logiciel est gratuit : pas de licence par utilisateur, pas d'abonnement, pas de redevance, et le prix ne bouge pas quand vous engagez deux consultants de plus. Ce que vous payez, c'est le travail. La mise en place, ce sont votre société, votre plan comptable et vos taxes, vos prestations et vos tarifs, vos clients, les modèles de projet et les écrans dont vos consultants et votre office manager ont besoin, délimités ensemble et chiffrés comme un projet. Les itérations, ce sont les règles dont vous découvrez le besoin une fois que ça tourne, comme une nouvelle approbation ou un rapport, petites et chiffrées une à une. La maintenance, c'est l'hébergement, les mises à jour, les sauvegardes et quelqu'un à appeler.

L'intégrateur, ADSYME, s'engage à ce que le total annuel de la mise en place, des itérations et de la maintenance ne dépasse jamais le coût, charges comprises, d'un employé junior, avec un support de niveau senior. La [page des coûts](/fr/cost) propose un exemple chiffré pour vingt-cinq personnes sur deux ans et un comparateur à remplir avec vos propres chiffres. Une conversation de trente minutes, via la [page de contact](/fr/contact), suffit pour esquisser un premier périmètre.

:::faq
### Pouvons-nous facturer un forfait mensuel et voir quand même la rentabilité du projet ?
Oui. Le forfait est une ligne de prestation facturée sur la quantité commandée, et les heures encodées sur le projet portent leur coût, si bien que le chiffre d'affaires et le coût du projet se trouvent sur le même compte analytique. Un montant payé d'avance peut être reporté et reconnu mois par mois.

### Nos consultants doivent-ils ouvrir tout le système pour encoder leur temps ?
Non. Les heures s'encodent sur une tâche depuis le tableau des tâches ou depuis Mon travail, et la même action est un seul appel par l'API, si bien qu'un petit écran sur téléphone ou un robot peut encoder du temps sous la clé propre à chaque consultant. La base de données applique les mêmes règles quel que soit le chemin par lequel les heures arrivent.

### Où va la paie ?
En dehors de SORlean. Les collaborateurs, les contrats, les congés, les présences et les notes de frais y sont ; la fiche de paie elle-même n'y est pas, et ce n'est pas prévu. Le résultat de votre secrétariat social est comptabilisé dans le grand livre comme n'importe quelle autre écriture.

### Un client peut-il voir l'avancement de son projet ?
Oui, quand la visibilité du projet est réglée sur le portail. Le contact du client se connecte et voit le projet, ses devis, ses commandes et ses factures, et rien de vos coûts, de vos tarifs ni de vos autres clients.
:::
