# SORlean pour les grossistes et les distributeurs

Un grossiste vit de l'écart entre ce que les clients commandent et ce qui se trouve dans l'entrepôt. Cette page suit une journée de ce travail sur la démo en direct, Northwind Trading, qui est elle-même un distributeur : du devis à l'encaissement, les achats et les réceptions, le stock et le réapprovisionnement, les livraisons, la facturation et le paiement, la banque, et la comptabilité de trois sociétés. À la fin, vous saurez ce qui fonctionne aujourd'hui, ce que vous ajouteriez, où sont les limites et ce que cela coûterait.

## L'entreprise

Northwind Trading vend du mobilier de bureau, du matériel informatique et des fournitures de cuisine à des entreprises, avec en complément l'installation et le conseil en aménagement. Elle compte trois entités juridiques : la maison mère belge à Bruxelles, qui tient l'entrepôt d'Anvers et fait tourner tous les services, et deux filiales commerciales, Northwind France SAS à Lyon et Northwind Trading UK Ltd à Birmingham, qui tient ses comptes en livres sterling. Une trentaine de personnes travaillent dans le groupe : une équipe de vente, un responsable d'entrepôt, un acheteur, un comptable, une responsable RH et les personnes qui installent ce qui est vendu.

Ce qui fait mal dans une entreprise de ce genre est bien connu. Les devis s'écrivent dans un outil et les commandes se réencodent dans un autre. L'entrepôt apprend qu'une vente a eu lieu quand quelqu'un passe la porte. Le réapprovisionnement dépend de la mémoire d'une seule personne. Le comptable réencode les factures et rapproche les lignes bancaires à la main en fin de mois. Chaque filiale a son propre tableur, et consolider le groupe prend un week-end. Chaque passage de relais entre services est un endroit où les chiffres peuvent diverger.

## Une journée sur SORlean

La démo a un an d'historique, neuf personnes sous l'identité desquelles se connecter, et rien de ce que vous y faites ne peut la casser. Suivez la journée dans l'ordre où le travail se fait.

**Le matin : le pipeline et les devis.** Connectez-vous comme Sam Claes, commercial, et ouvrez [Devis et commandes](/app/signin?as=sam&next=/app/r/sales/sales_orders). Sam voit ses propres devis et commandes et ceux qui ne sont attribués à personne, rien de plus ; connectez-vous comme Maria Janssens, la responsable des ventes, et le [même écran](/app/signin?as=maria&next=/app/r/sales/sales_orders) montre toutes les commandes du groupe, filiales comprises. Personne n'a configuré de filtre : la base de données montre à chacun ce que son rôle autorise. Ouvrez un devis en brouillon comme Sam : les lignes portent le prix de la liste de prix et la TVA belge, et les totaux ont été calculés à l'enregistrement des lignes. Personne n'encode un total.

**Confirmer une commande.** Cliquez sur **Confirmer** sur un devis en brouillon. La commande est confirmée, une livraison est créée dans l'entrepôt d'Anvers et le stock est réservé, alors que Sam n'a aucun droit sur l'entrepôt. L'action a vérifié le droit de Sam sur la commande, puis a fait le reste en son nom. Si le client a une limite de crédit et que cette commande la dépasserait, la confirmation est refusée avec un message qui le dit. C'est le scénario appelé *One action, three domains* (une action, trois domaines) sur la [page d'accueil](/#try).

**À midi : l'entrepôt.** Connectez-vous comme Will De Backer, le responsable d'entrepôt, et ouvrez [Stock](/app/signin?as=will&next=/app/inventory). L'écran liste les réceptions, les livraisons et les transferts internes encore à traiter, les retards signalés, et le stock par produit et par entrepôt avec ce qui manque, ce qui est épuisé et ce qui est bas. Ouvrez la livraison créée par la confirmation de Sam : une zone de scan en haut accepte un lecteur de codes-barres ou l'appareil photo du téléphone, chaque scan dit où en est la ligne, et **Valider** fait sortir exactement ce qui a été scanné. Ce qui n'a pas été scanné part en reliquat. Le bon de livraison se télécharge en PDF, avec les quantités et jamais un prix.

**Réapprovisionnement et achats.** Northwind tient des règles de minimum et de maximum sur ses produits à forte rotation. Dans la démo, un article est sous son minimum, si bien que le réapprovisionnement a déjà rédigé une demande de prix au fournisseur. Ouvrez [Commandes fournisseurs](/app/signin?as=will&next=/app/r/purchasing/purchase_orders) comme Will pour la voir. Confirmer une commande fournisseur crée la réception attendue ; valider la réception met la marchandise en stock ; **Créer la facture** transforme ce qui a été reçu en facture fournisseur. Une commande fournisseur confirmée garde ses lignes, ses prix et ses quantités : pour la modifier, vous l'annulez et en confirmez une corrigée, de sorte que ce que le fournisseur a accepté est ce que le système montre.

**L'après-midi : la facturation et la banque.** Connectez-vous comme Alex Dubois, le comptable, et ouvrez [Factures](/app/signin?as=alex&next=/app/r/accounting/journal_entries). Une facture créée depuis une commande ne porte que les lignes de produits ; les lignes de TVA, la créance et les totaux sont dérivés, et la comptabilisation lui donne son numéro. Ouvrez ensuite [Banque](/app/signin?as=alex&next=/app/bank). Les lignes d'extrait du compte bancaire sont listées, celles qui restent à rapprocher d'abord. Sélectionner une ligne montre les correspondances suggérées, avec un score et les raisons, par exemple une communication structurée qui correspond à une facture ou un montant égal à un solde ouvert. **Rapprochement automatique** comptabilise d'un coup celles qui sont certaines. Les extraits arrivent en fichiers camt.053, CODA, MT940, OFX ou CSV, ou par un flux bancaire.

**En fin de journée : le groupe.** Connectez-vous comme Olivia Peeters, l'administratrice, et changez de société dans la barre du haut, sur l'écran des [écritures](/app/signin?as=admin&next=/app/r/accounting/journal_entries) : la Belgique, la France, puis le Royaume-Uni en livres. Chaque société a son propre plan comptable, ses taux de TVA et ses régimes de TVA, et la page [Finances](/app/finance) consolide la maison mère avec ses filiales. Ouvrez [Mon travail](/app/signin?as=maria&next=/app/work) comme Maria pour y trouver la tâche *Large order approval* (approbation des grandes commandes) qui l'attend : les commandes de plus de 10 000 passent par une étape d'approbation avant d'avancer, et l'approbateur n'est jamais la personne qui a créé la commande.

:::matrix Le flux du devis à l'encaissement sur la démo : qui appuie sur le bouton, et ce que la base de données fait seule
Étape | Ventes (Sam, Maria) | Entrepôt (Will) | Comptabilité (Alex) | Fait par la base de données
Rédiger le devis et ses lignes | yes | no | no | Prix, TVA et totaux
Confirmer la commande | yes | no | no | Contrôle de crédit, livraison créée, stock réservé
Préparer, scanner et valider la livraison | no | yes | no | Stock sorti, reliquat pour le reste, quantités livrées sur la commande
Créer et comptabiliser la facture | no | no | yes | Lignes de TVA et de créance, le numéro de facture
Enregistrer ou rapprocher le paiement | no | no | yes | Suggestions de correspondance, la facture marquée payée
Approuver une commande de plus de 10 000 | Maria | no | no | La tâche dans Mon travail, jamais pour l'auteur de la commande
:::

## Ce qui fonctionne aujourd'hui

Tout ce qui précède est dans le produit et testé de bout en bout : les contacts et les sociétés, les prospects et un pipeline, les devis et les commandes clients, la facturation depuis les commandes selon les quantités commandées ou livrées, les achats de la demande de prix à la facture fournisseur, les entrepôts, les transferts, les niveaux de stock, les lots, les règles de réapprovisionnement, les codes-barres et les coûts d'approche. La comptabilité est en partie double, avec les états légaux de la Belgique, de la France, du Royaume-Uni, du Luxembourg et des Pays-Bas, les déclarations TVA aux formats officiels, les rappels de paiement par niveaux, les virements et les domiciliations SEPA, les fichiers de facture électronique Peppol BIS 3 et Factur-X, le rapprochement bancaire et les flux bancaires par un fournisseur PSD2, les immobilisations, les budgets et la consolidation. Multi-sociétés, multi-devises et multi-pays dès le premier jour, comme le montrent les trois sociétés de la démo.

Deux choses qu'un patron de distribution demande souvent sont là aussi. Une cliente du portail, Margaret Holt chez Globex, se connecte et voit [les commandes et les factures de sa société](/app/signin?as=globex&next=/app/r/sales/sales_orders), et rien de vos coûts ni de votre personnel. Et un agent IA en lecture seule, Robo, lit chaque commande et chaque fiche de stock des trois sociétés et se voit refuser toute modification, par les mêmes règles qui la refusent à une personne. La liste complète des domaines est dans [les domaines métier](/docs/modules) (en anglais), et les chiffres mesurés sur [pourquoi SORlean](/fr/why).

## Ce que vous ajouteriez

Les premières itérations d'un distributeur portent d'habitude sur le contrôle et sur les partenaires autour de l'entrepôt.

- **Un fournisseur doit être approuvé avant de recevoir une commande.** Une petite table, une action et une règle qui refuse la confirmation tant que les achats n'ont pas approuvé le fournisseur : [la recette d'approbation des fournisseurs](/docs/recipes#create-a-supplier-approval-process).
- **Les commandes fournisseurs au-delà d'un montant demandent une seconde signature.** Soit un workflow avec une étape d'approbation, qui ne demande aucune nouvelle table, soit le même mécanisme que l'approbation des ventes que la démo fait déjà tourner : [autoriser les commandes fournisseurs au-delà d'un seuil](/docs/recipes#implement-purchase-order-authorisation-above-a-threshold).
- **Les commandes confirmées partent chez le transporteur, et ses confirmations reviennent.** Des événements et des webhooks signés à l'aller, une seule action, sûre à rejouer, au retour : [connecter un système opérationnel externe](/docs/recipes#integrate-an-external-operational-system).
- **Un client a ses propres prix avec des paliers de quantité.** Les listes de prix et les règles de prix le font déjà sans toucher à la structure : [une règle de prix propre à un client](/docs/recipes#add-a-customer-specific-pricing-rule). Quand la facturation électronique B2B belge doit être envoyée plutôt qu'exportée, l'[extension Peppol](/docs/ext-peppol) ajoute un point d'accès certifié.

## Les limites

Pour un grossiste, voici les points de la [page des limites](/docs/limitations) qui comptent le plus. Le stock valorisé en FIFO l'est en réalité au coût moyen. Les kits ne sont pas éclatés à la vente, et une vente en dropshipping n'a pas de livraison propre. Les déclarations TVA, les fichiers SEPA et les factures électroniques sont produits pour que vous les transmettiez ; le portail fiscal, votre banque ou un point d'accès Peppol s'occupe de l'envoi. Il n'y a ni relevé intracommunautaire, ni listing clients annuel, ni déclaration Intrastat. Les flux bancaires passent par un seul fournisseur et se synchronisent à la demande. La localisation existe pour cinq pays, et un comptable devrait relire le pack avant que vous y teniez vos comptes légaux. Les écrans existent et sont testés, mais le produit est le système de référence, et la plupart des entreprises reçoivent des écrans façonnés pour leur propre entrepôt et leurs propres bureaux.

## Ce que ça coûterait

Le logiciel est gratuit : pas de licence par utilisateur, pas d'abonnement, pas de redevance, et il ne coûte pas plus cher quand vous engagez un deuxième acheteur ou un troisième commercial. Ce que vous payez, c'est le travail. La mise en place, ce sont vos sociétés, vos plans comptables et vos taxes, vos produits et vos listes de prix, vos clients et vos fournisseurs, les écrans dont votre entrepôt et votre équipe de vente ont besoin, et les connexions avec votre banque et vos transporteurs, délimités ensemble et chiffrés comme un projet. Les itérations, ce sont les règles dont vous découvrez le besoin une fois que ça tourne, petites et chiffrées une à une. La maintenance, c'est l'hébergement, les mises à jour, les sauvegardes et quelqu'un à appeler.

L'intégrateur, ADSYME, s'engage à ce que le total annuel de la mise en place, des itérations et de la maintenance ne dépasse jamais le coût, charges comprises, d'un employé junior, avec un support de niveau senior. La [page des coûts](/fr/cost) propose un exemple chiffré pour vingt-cinq personnes sur cinq ans et un comparateur à remplir avec vos propres chiffres. Trente minutes avec l'intégrateur, via la [page de contact](/fr/contact), suffisent pour esquisser un premier périmètre.

:::faq
### Nous avons deux entrepôts et un comptoir de vente. Est-ce que ça convient ?
Oui. Les entrepôts, les emplacements, les transferts internes entre eux et les routes d'approvisionnement font partie du stock, et la caisse vend depuis un entrepôt qui lui est propre. Le stock ne change que par un mouvement de stock, si bien que la quantité que vous voyez à un endroit est celle que la comptabilité et l'autre entrepôt voient.

### Nos filiales utilisent un autre plan comptable. Est-ce un problème ?
Non, c'est ainsi que la démo fonctionne. Chaque société a son propre plan comptable, ses taxes et ses régimes de TVA, issus du pack de localisation de son pays, et la page Finances consolide le groupe. Cinq packs existent aujourd'hui : la Belgique, la France, le Royaume-Uni, le Luxembourg et les Pays-Bas.

### Nos clients peuvent-ils voir leurs commandes sans nous appeler ?
Oui. Un client du portail se connecte et voit ses propres devis, commandes et factures, et télécharge les PDF. Les prix de revient, les marges et les noms de vos collaborateurs ne sont pas accordés à son rôle, si bien qu'aucun écran et aucune requête ne peut les lui montrer.

### Qu'arrive-t-il à une commande confirmée par erreur ?
Une commande confirmée ne peut pas être modifiée, parce qu'elle est ce que le client a accepté. Vous l'annulez, ce qui libère le stock réservé, et vous en confirmez une corrigée. Chaque étape est dans l'historique de la fiche, avec qui a fait quoi et quand.
:::
