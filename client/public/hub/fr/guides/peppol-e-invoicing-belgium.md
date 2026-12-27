# Factures Peppol en Belgique : ce que doit faire une PME

Depuis le 1er janvier 2026, une entreprise belge qui envoie une facture à une autre entreprise belge doit l'envoyer sous forme de facture électronique structurée, via le réseau Peppol. Un PDF par e-mail ne compte plus. Ce guide dit en quoi consiste l'obligation et qui elle concerne, ce qu'est un point d'accès et pourquoi il vous en faut un, à quoi ressemble la déduction fiscale sur le coût, ce que SORlean produit aujourd'hui et ce qu'il ne fait pas, et les questions à poser à tout éditeur de logiciel avant de vous reposer sur lui pour cela.

## L'obligation

Le site du gouvernement fédéral consacré à la facturation électronique le dit en une phrase : depuis le 1er janvier 2026, toutes les entreprises belges assujetties à la TVA doivent utiliser des factures électroniques structurées dans leurs transactions entre elles. Les factures circulent directement entre les logiciels des deux entreprises. Envoyer un PDF par e-mail ou via une plateforme ne suffit pas.

Quatre points découlent des indications officielles.

- **Si vous avez un numéro de TVA belge, cela vous concerne.** La taille n'y change rien ; une entreprise d'une personne et une entreprise de cinquante personnes sont sous la même règle.
- **Cela couvre les factures entre entreprises belges assujetties à la TVA.** Les factures aux particuliers ne sont pas concernées. Les factures aux pouvoirs publics sont électroniques depuis plus longtemps, sous des règles distinctes.
- **Recevoir compte autant qu'envoyer.** Une entreprise qui ne vend qu'à des consommateurs doit tout de même pouvoir recevoir des factures structurées de ses fournisseurs, et avoir adapté ses systèmes pour cela.
- **Le format est structuré, selon la norme européenne.** Le format par défaut sur le réseau belge est Peppol BIS Billing 3.0, qui met en œuvre la norme européenne EN 16931. Une facture structurée est un fichier qu'une machine lit, avec le vendeur, l'acheteur, les lignes, les taxes et les totaux dans des champs définis, et non une image de facture.

Les conseillers signalent aussi des sanctions en cas de non-conformité, avec des amendes forfaitaires qui augmentent en cas de récidive ; le site officiel et votre comptable sont les bons endroits pour confirmer les montants en vigueur. Le risque pratique, pour la plupart des petites entreprises, est plus simple : un client dont le système attend une facture structurée ne traitera pas un PDF, et le paiement attend.

## Ce qu'est un point d'accès

Peppol est un réseau, pas un produit. Personne n'envoie une facture « à Peppol » ; elle voyage du logiciel de l'expéditeur, par le point d'accès de l'expéditeur, vers le point d'accès du destinataire, jusque dans le logiciel du destinataire. Les indications officielles le comparent à un réseau de télécommunications : votre logiciel s'y connecte de façon sécurisée, et celui de votre client aussi.

Un **point d'accès** est le prestataire certifié qui vous connecte. Il enregistre votre adresse Peppol sur le réseau (en Belgique, généralement dérivée de votre numéro d'entreprise), valide chaque document selon les règles officielles avant qu'il ne parte, le livre, suit s'il est arrivé, et reçoit les documents qui vous sont adressés. Les entreprises ne rejoignent pas le réseau elles-mêmes ; elles s'y connectent par un prestataire.

Les points d'accès sont un marché. Certains sont intégrés à des logiciels comptables ; d'autres sont des services indépendants avec un prix public par document ou par mois, souvent gratuits pour les faibles volumes. Le site belge tient une liste de logiciels conformes, et OpenPeppol liste les prestataires certifiés. Celui que vous utilisez est votre choix, et ce n'est pas forcément celui que votre éditeur de logiciel préfère.

## La déduction de 120 %, jusqu'à la fin de 2027

Pour compenser le coût de l'adaptation, le gouvernement a pris deux mesures pour les PME et les indépendants. Celle que la plupart des entreprises de 20 à 50 personnes peuvent utiliser : pour les périodes imposables 2024 à 2027, les petites PME et les indépendants qui recourent à des formules d'abonnement peuvent déduire 120 % de la dépense pour les programmes de facturation. Le guide d'ADEBO pour les PME belges lit la mesure comme couvrant les coûts directement liés à la mise en œuvre de la facturation électronique, tels que l'abonnement au logiciel et le conseil, jusqu'à la fin de 2027. La seconde mesure a porté la déduction pour investissement numérique à 20 % à partir du 1er janvier 2025.

Deux précautions. La déduction porte sur la dépense elle-même, et c'est votre comptable qui décide de ce qui est admissible pour votre entreprise et si vous comptez comme petite PME. Et la fenêtre se ferme avec la période imposable 2027 : le travail fait en 2026 et 2027 y entre, celui qu'on laisse à 2028 non.

## Ce que SORlean produit aujourd'hui

SORlean génère la facture structurée. Une facture client ou une note de crédit comptabilisée peut être produite dans deux formats :

- **Peppol BIS Billing 3.0**, le format UBL que le réseau belge utilise par défaut.
- **Factur-X**, le format Cross Industry Invoice utilisé en France et en Allemagne, dans le profil de la norme européenne.

Le document porte le vendeur et l'acheteur avec leurs numéros de TVA et leurs adresses Peppol. Pour une entreprise belge, l'adresse Peppol est dérivée du numéro d'entreprise sauf si vous en fixez une explicitement ; pour les autres pays, elle est dérivée du numéro de TVA. Les lignes portent les catégories de TVA européennes et les codes d'exonération. Le fichier est stocké comme pièce jointe de la facture et mis en file comme document en attente d'envoi, si bien qu'il existe une trace de chaque facture produite et de son état. Un document qui ne peut pas être valide, parce qu'un tiers n'a pas de pays ou pas d'adresse Peppol, ou parce qu'une ligne porte plusieurs taxes, est refusé avant d'être construit, avec un message qui dit quoi corriger. La [page sur le recouvrement et la facturation électronique](/docs/accounting-collections) (en anglais) décrit tout cela, y compris la façon de l'appeler.

## Ce que SORlean ne fait pas

**La transmission.** SORlean n'envoie pas le fichier sur le réseau, ne suit pas sa livraison et ne reçoit pas les factures de vos fournisseurs. Il produit le document et le met en file ; un point d'accès doit le prendre en charge. C'est la même frontière que pour les déclarations TVA et les fichiers de paiement SEPA, que SORlean exporte dans les formats officiels pour que vous les déposiez.

Il y a deux façons de combler l'écart. La première est de télécharger le fichier et de le déposer sur le portail d'un point d'accès, ce qui convient à une entreprise qui émet quelques factures par mois. La seconde est de connecter la file à un point d'accès, de sorte que chaque facture comptabilisée parte d'elle-même et que chaque facture fournisseur entrante devienne une facture en brouillon. Le [prompt d'extension Peppol](/docs/ext-peppol) décrit exactement cela : un connecteur vers un point d'accès certifié avec envoi validé, statut de livraison, factures fournisseurs reçues en brouillon, refus des factures en double quel que soit le canal par lequel elles arrivent, et conservation des originaux inchangés pendant la durée légale de conservation. Il suggère un point d'accès belge pour commencer, avec une formule gratuite pour les faibles volumes et des prix publics au-delà, et il est écrit comme un cahier des charges que votre intégrateur ou un agent de programmation exécute. Le point d'accès vous facture directement son service ; c'est l'un des coûts extérieurs que la [page des coûts](/fr/cost) liste comme n'étant pas dans le chiffre.

**Un PDF hybride Factur-X.** SORlean produit le fichier de données Factur-X ; il ne l'incorpore pas encore dans le PDF de la facture pour en faire le fichier hybride que les destinataires français attendent parfois.

**Les autres listings légaux.** Il n'y a pas aujourd'hui de relevé intracommunautaire, de listing annuel des clients assujettis ni d'Intrastat. La [page des limites](/docs/limitations) les liste sous la comptabilité.

## Ce qu'il faut demander à un éditeur de logiciel

Que vous parliez à votre éditeur actuel, à un nouveau ou à un intégrateur, ces questions séparent le marketing des faits.

1. **Quel format produisez-vous ?** La réponse doit nommer Peppol BIS Billing 3.0 et la norme européenne. « Nous envoyons des PDF par e-mail » n'est pas une réponse.
2. **Pouvons-nous recevoir, et pas seulement envoyer ?** L'obligation joue dans les deux sens, et un système qui ne sait pas transformer une facture structurée entrante en facture fournisseur en brouillon laisse votre comptable réencoder.
3. **Quel point d'accès, et pouvons-nous choisir ?** Certains produits en imposent un ; d'autres laissent connecter n'importe quel prestataire certifié. Un point d'accès imposé est pratique jusqu'à ce que ses tarifs changent.
4. **Que devient une facture rejetée ?** Le réseau ou le destinataire peut rejeter un document qui échoue à la validation. Vous devez savoir qui est prévenu et comment on corrige.
5. **Où sont conservés les originaux, et pendant combien de temps ?** La facture telle qu'envoyée ou reçue est l'original légal, et doit être conservée inchangée pendant la durée de conservation. Demandez où elle vit et si vous pouvez l'emporter.
6. **Combien cela coûte-t-il par document, et que se passe-t-il à notre volume ?** Par document, par mois ou compris dans le prix par utilisateur ; chaque formule convient tant que vous savez laquelle c'est.
7. **Les données sont-elles à nous ?** La question qui compte le plus le jour où vous changez de système ; le guide [À qui appartiennent vos données d'entreprise](/fr/guides/who-owns-your-data) dit ce qu'il faut écouter.

## Ce que ce guide ne couvre pas

Ce guide porte sur l'obligation belge entre entreprises. La France a son propre calendrier de facturation électronique et de e-reporting, et d'autres pays avancent à leur rythme ; une entreprise active dans plusieurs pays devrait interroger son comptable sur chacun. La Belgique a aussi annoncé, à partir de 2028, une transmission en quasi temps réel des données de facturation à l'administration fiscale, à laquelle une connexion à un point d'accès prépare mais que ce guide ne décrit pas. La localisation de SORlean couvre la Belgique, la France, le Royaume-Uni, le Luxembourg et les Pays-Bas, et un comptable devrait relire le pack de localisation avant que l'entreprise n'y tienne sa comptabilité légale. Rien sur cette page n'est un conseil fiscal.

:::faq
### Nous ne vendons qu'à des particuliers. Devons-nous faire quelque chose ?
Oui, du côté de la réception. Vos fournisseurs sont tenus de vous envoyer des factures structurées, donc il vous faut une adresse Peppol et un logiciel ou un service capable de les recevoir. L'obligation d'envoi ne s'applique pas aux factures adressées aux particuliers.

### Pouvons-nous continuer à envoyer des PDF par e-mail encore un moment ?
Entre entreprises belges assujetties à la TVA, non : l'obligation s'applique depuis le 1er janvier 2026, et le système d'un client peut refuser un PDF. Beaucoup d'entreprises font les deux pendant une transition : la facture structurée par le réseau, et un PDF par e-mail comme copie de courtoisie. C'est la facture structurée qui est la facture.

### SORlean suffit-il à lui seul pour respecter l'obligation ?
Il produit le document conforme et en garde la trace, ce qui est la moitié de l'obligation. L'autre moitié, envoyer et recevoir par le réseau, demande un point d'accès, soit en y déposant le fichier, soit en connectant la file grâce à l'extension. Votre intégrateur le met en place dans le cadre du périmètre, et la redevance du point d'accès est à part.

### La déduction de 120 % vaut-elle la peine d'être planifiée ?
Pour une entreprise qui dépense quelques milliers d'euros en logiciel et en conseil pour la facturation électronique, elle réduit sensiblement le coût net, et elle s'arrête avec la période imposable 2027. Demandez à votre comptable de confirmer ce qui est admissible chez vous ; les règles, c'est à lui de les lire, pas à un éditeur de logiciel.

### Quel logiciel comptable prend en charge Peppol en Belgique ?
La plupart des logiciels de comptabilité et de facturation belges envoient et reçoivent désormais des factures Peppol, via un point d'accès intégré ou celui d'un partenaire. Le site officiel einvoice.belgium.be tient une liste de solutions logicielles conformes. Passez chaque candidat au crible des sept questions ci-dessus, en commençant par la réception. SORlean produit des factures et des notes de crédit Peppol BIS Billing 3.0 et se connecte au point d'accès de votre choix.

### Peut-on envoyer des factures Peppol gratuitement ?
Parfois. Plusieurs points d'accès certifiés sont gratuits à faible volume, et certains logiciels comptables incluent l'envoi dans leur abonnement. Hermes, la plateforme publique gratuite sur laquelle comptaient certaines petites entreprises, a fermé fin 2025, et l'État ne propose aucun outil gratuit pour les factures entre entreprises. Pour les factures aux pouvoirs publics, le portail Mercurius permet de saisir une facture à la main.

### Comment fonctionnent les notes de crédit sur Peppol ?
Dans Peppol BIS Billing 3.0, la note de crédit est un type de document à part, pas une facture négative, et elle circule sur le réseau de la même façon, en général avec une référence à la facture qu'elle corrige. L'obligation couvre les notes de crédit comme les factures. SORlean produit pour une note de crédit comptabilisée le même fichier structuré que pour une facture.

### Qu'est-ce que Mercurius, et quel est son lien avec Peppol ?
Mercurius est le service courrier électronique des pouvoirs publics belges : la plateforme par laquelle ils reçoivent leurs factures. Elle est connectée à Peppol, si bien qu'une facture envoyée sur Peppol par n'importe quel point d'accès arrive à l'entité publique à laquelle elle est adressée. Son portail web permet aussi à un fournisseur de saisir une facture ou une note de crédit à la main tant que son logiciel ne sait pas encore en produire.

### Comment un commerçant équipé d'un logiciel de caisse gère-t-il la facturation électronique Peppol ?
Les ventes aux particuliers à la caisse sont hors du champ de l'obligation. Quand un client professionnel demande une facture, celle-ci doit être une facture Peppol structurée : soit le logiciel de caisse ou le logiciel comptable qui le prolonge l'émet, soit vous établissez la facture dans votre logiciel de facturation plutôt qu'à la caisse. Comme toute entreprise, le commerce doit aussi pouvoir recevoir les factures Peppol de ses fournisseurs.

### Qu'est-ce qu'une plateforme Peppol ?
En général, un point d'accès, ou un logiciel qui en intègre un. Peppol lui-même est un réseau aux règles communes, pas une plateforme sur laquelle on se connecte ; on s'y raccorde par un prestataire certifié, comme le décrit la partie sur le point d'accès.
:::

## Sources

- SPF Finances / einvoice.belgium.be, « Structured electronic invoices between companies are compulsory since 2026 », https://einvoice.belgium.be/en/article/structured-electronic-invoices-between-companies-are-compulsory-2026, consulté en décembre 2026
- ADEBO, « ERP PME : le guide complet pour choisir le bon logiciel en Belgique » (novembre 2026), https://www.adebo.be/blog/les-conseils-adebo-1/erp-pme-le-guide-complet-pour-choisir-le-bon-logiciel-en-belgique-10, consulté en décembre 2026
- OpenPeppol, « Peppol certified service providers », https://peppol.org/members/peppol-certified-service-providers/, consulté en décembre 2026
- SPF BOSA / einvoice.belgium.be, « Mercurius: the electronic mail room for our public entities », https://einvoice.belgium.be/en/article/mercurius-electronic-mail-room-our-public-entities, consulté en décembre 2026
