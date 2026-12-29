# SORlean et Exact Online

Cette page s'adresse au dirigeant ou au responsable financier d'une entreprise de 20 à 50 personnes qui tient sa comptabilité dans Exact Online, ou dont le comptable le fait, et qui regarde maintenant le stock, les commandes et les projets par-dessus. À la fin, vous saurez ce qu'Exact Online propose à chaque palier, ce qu'il coûte à mesure que l'entreprise grandit, où vivent ses règles, et ce que demande sur SORlean chaque chose qu'il fait. Chaque fait sur Exact vient des pages de prix belges et de la documentation d'Exact lui-même, avec le mois où nous l'avons vérifié.

## En bref

Exact Online est un logiciel cloud de comptabilité et de gestion d'un éditeur néerlandais, vendu en abonnements mensuels par paliers, avec un nombre fixe d'utilisateurs et de dossiers inclus et un prix par utilisateur supplémentaire. SORlean est un système de référence gratuit dont les règles vivent dans une base de données PostgreSQL qui vous appartient ; il couvre la comptabilité, les commandes, le stock, le personnel et les projets au même endroit, et ce que vous payez, c'est du travail de mise en place, pas des abonnements. Exact est l'outil du comptable que beaucoup d'entreprises ont déjà ; SORlean est le système unique sur lequel l'entreprise tourne, avec la comptabilité comme l'un de ses domaines. Pour une entreprise de 20 à 50 personnes, nous pensons que SORlean est le meilleur choix, et cette page dit pourquoi : tout ce qu'Exact livre et que SORlean ne livre pas est du travail sur le même schéma, inscrit dans le périmètre du forfait, alors que ce que SORlean vous donne, des règles que la base de données impose à tous les programmes, aucune licence par utilisateur et un système qui vous appartient, ne s'ajoute à Exact à aucun prix.

## Quand Exact Online reste le choix raisonnable

- Votre comptable tient à garder la comptabilité dans Exact et vous ne voulez pas de cette discussion. Même alors, la réponse de SORlean est un accès en lecture seule pour le comptable et des exports du journal, ce qui est déjà la façon dont la plupart des comptables reçoivent la comptabilité d'un client.
- Vous êtes une personne, ou deux, qui a besoin de facturer et de déclarer la TVA et de rien d'autre, et cela pour des années ; un abonnement au palier le plus bas est plus simple que n'importe quel système de référence.

La liste s'arrête là. Les autres raisons habituellement avancées pour Exact, des déclarations préparées dans le produit, Peppol depuis le produit, les liaisons bancaires, l'hébergement par l'éditeur, de l'IA dans la comptabilité, une marketplace d'applications partenaires, sont reprises plus bas avec ce que chacune demande sur SORlean, parce qu'aucune n'est une raison de louer les règles de votre entreprise.

## Choisissez SORlean si

- Vos commandes, votre stock, vos projets et votre personnel ont dépassé l'outil comptable, et vous voulez un seul système de référence pour tout cela, avec la comptabilité dedans.
- Vous voulez que le coût cesse de suivre les utilisateurs, les dossiers et les volumes de factures.
- Vous voulez que les règles de l'entreprise, des limites de crédit à qui voit quoi, soient imposées dans une seule base de données, pour chaque application et chaque agent.
- Vous avez des sociétés dans plus d'un de ces pays, la Belgique, la France, le Royaume-Uni, le Luxembourg et les Pays-Bas, et vous les voulez dans un seul système.
- Vous voulez des écrans façonnés pour vos collaborateurs et un intégrateur qui s'engage sur un plafond de coût annuel.
- Vous acceptez que les fichiers légaux soient exportés pour que vous les transmettiez, et que votre intégrateur fasse tourner la base de données.

## Les faits côte à côte

:::matrix Exact Online et SORlean sur les neuf questions qu'un acheteur devrait poser, vérifié en décembre 2026
Critère | Exact Online | SORlean
Licence | Propriétaire ; abonnement | MIT, pour tout le produit
Modèle de prix | Paliers mensuels ; Boekhouden (comptabilité) en Belgique de 49 € à 299 € par mois, Handel (commerce) de 269 € à 699 € par mois, avec un ou deux utilisateurs inclus et de 23 € à 65 € par mois par utilisateur supplémentaire ; volumes de factures et de lignes d'écriture plafonnés par palier | Logiciel gratuit ; vous payez la mise en place, les itérations et la maintenance, selon un périmètre propre à l'entreprise
Où il tourne | Hébergé par l'éditeur (cloud uniquement) | Hébergé par vous ou par votre intégrateur ; ce n'est pas un service hébergé
Où vivent les règles | Dans l'application de l'éditeur | Dans la base de données PostgreSQL : contraintes, déclencheurs, politiques par ligne, actions
Accès aux données et export | Import et export des données financières à chaque palier ; API REST avec accès par division ; Volume Packs à 250 € par mois pour un trafic API supérieur à la moyenne en Premium | Accès direct à PostgreSQL ; un pg_dump, c'est toute l'entreprise ; API REST générée depuis le schéma
Personnalisation | Paramétrage flexible et champs propres au palier Premium ; modules partenaires de l'app store | En SQL : une table, une contrainte, une action, avec une migration et des tests ; champs personnalisés sans changer le schéma
Qui met en place | Commande en ligne en libre-service, experts d'Exact, comptables, modules partenaires | Votre intégrateur (ADSYME ou un autre) ou votre propre technicien
API et agents IA | API REST (api/v1, par division) ; agents IA de l'éditeur pour les factures d'achat, le rapprochement bancaire, le suivi des débiteurs et le support | REST avec un contrat OpenAPI ; les agents sont des utilisateurs avec une clé limitée et une personne responsable nommée ; serveur MCP
Pays et facturation électronique | Éditions belge et néerlandaise ; envoi et réception Peppol à chaque palier de comptabilité ; déclarations de TVA et relevés intracommunautaires préparés dans le produit | Packs de localisation pour BE, FR, GB, LU, NL ; Peppol BIS 3 et Factur-X exportés, transmission par votre point d'accès
:::

Précisions sur les cases. Sur la page belge de comptabilité, Essentials (49 € par mois) comprend un utilisateur, un dossier, une liaison bancaire et 25 factures de vente par mois, et ne peut pas être étendu ; Plus (99 €) comprend deux utilisateurs, deux dossiers et 100 factures ; Professional (159 €) et Premium (299 €) comprennent deux utilisateurs et des factures illimitées, le reporting multi-sociétés étant réservé à Premium. Un utilisateur supplémentaire coûte 23 € par mois sur Plus et Professional, et 49 € sur Premium. Sur la page belge de commerce, Essentials (269 €), Plus (449 €), Professional (599 €) et Premium (699 €) comprennent chacun un utilisateur et deux dossiers, avec un utilisateur supplémentaire à respectivement 26 €, 35 €, 43 € et 65 € par mois ; les liaisons avec une caisse ou une boutique en ligne sont des modules partenaires. Les deux pages indiquent que des tarifs adaptés s'appliquent à partir de la première date de facturation de 2027.

## Ce qu'Exact Online livre et que SORlean ne livre pas, et ce qu'il faut pour l'ajouter

Tout ce que fait Exact, ce sont des tables, des règles et des écrans, et le schéma de SORlean est construit pour qu'un intégrateur, ou un agent de programmation qui travaille depuis un prompt soigneusement rédigé, ajoute exactement cela : des tables qui suivent les conventions, des règles que la base de données impose, des écrans générés depuis le contrat, avec une migration et des tests. La [bibliothèque de prompts](/prompts) (en anglais) en contient de tout prêts, et [Extending SORlean](/docs/extending) (en anglais) donne les règles. Rien n'empêche un intégrateur de façonner SORlean aux exigences exactes d'une entreprise ; la liste ci-dessous est le périmètre de ce travail, pas une liste de raisons de choisir Exact.

- **Des déclarations préparées et déposées depuis le produit.** SORlean prépare la déclaration de TVA dans la présentation officielle de chacun de ses cinq pays, avec le XML Intervat et un export HMRC MTD, et vous ou votre comptable la déposez sur le portail. Le relevé intracommunautaire n'est pas dans SORlean aujourd'hui ; c'est un rapport sur des lignes d'écriture que la base de données détient déjà, un prompt d'extension sur le même schéma, dans le forfait mensuel.
- **L'envoi et la réception Peppol dans le produit.** L'[extension Peppol](/docs/ext-peppol) (en anglais) ajoute un point d'accès certifié et prépare les factures fournisseurs reçues en brouillon ; si vous facturez sur Peppol dès le premier jour, elle entre dans le périmètre du démarrage. D'ici là, SORlean exporte le fichier BIS 3 et le point d'accès de votre comptable l'envoie. Le [guide Peppol](/fr/guides/peppol-e-invoicing-belgium) explique ce que l'obligation belge demande à une PME.
- **Les liaisons bancaires.** SORlean relie un journal de banque à la banque par le prestataire PSD2 que décrit sa [documentation bancaire](/docs/accounting-bank) (en anglais), et importe en plus les extraits camt.053, CODA, MT940, OFX et CSV.
- **Un service hébergé par l'éditeur.** Votre intégrateur fait tourner SORlean sur un compte qui vous appartient, pour environ 20 £ d'hébergement par mois, sauvegardes et mises à jour comprises dans le forfait. Vous avez le même service sans l'éditeur entre vous et vos données.
- **Des agents IA pour les factures d'achat et les débiteurs.** L'assistant de SORlean lit un ticket ou une facture fournisseur et en fait un brouillon, avec vos propres droits, et rapproche les extraits bancaires avec des règles de correspondance. Un agent qui traite seul les factures d'achat ou relance les débiteurs est un utilisateur de SORlean avec une clé limitée et une personne responsable nommée, construit comme un prompt d'extension, et la base de données lui refuse exactement ce qu'elle refuserait à une personne.
- **Rien à construire.** Sur SORlean, le démarrage coûte 5 000 £ avec une première version en deux semaines, selon un périmètre fixé avant le prix. Ce que vous recevez au bout de ces deux semaines est façonné pour votre entreprise plutôt que pour un palier, et chaque changement ultérieur vous reste acquis.
- **Une marketplace d'applications partenaires.** L'API REST générée expose chaque table et chaque action sous les mêmes permissions, et le serveur MCP permet à un agent IA de les découvrir et de les utiliser. Une intégration est un prompt contre ce contrat, pas un produit que l'on choisit dans une boutique. La paie est la seule chose que SORlean laisse volontairement au secrétariat social ou au prestataire de paie, comme le font la plupart des entreprises de cette taille.
- **Un autre pays.** Un [pack de localisation](/docs/localisation) (en anglais) est un plan comptable, des régimes de taxe et des grilles de déclaration de TVA construits depuis les sources officielles, relus par un comptable du pays. Cinq sont livrés aujourd'hui ; le suivant est un travail borné, inscrit dans le périmètre, pas une raison de choisir un autre produit.

## Là où SORlean est le meilleur choix

- **Un seul système pour la comptabilité, les commandes, le stock, le personnel et les projets.** Chez Exact, le commerce et la comptabilité sont des abonnements séparés, avec des prix par utilisateur séparés, et la caisse et la boutique en ligne sont des modules partenaires. Dans SORlean, ce sont des domaines de la même base de données : confirmer une commande réserve le stock, la livrer met la commande à jour, la facturer passe l'écriture, dans une seule transaction.
- **Un coût qui ne suit ni les utilisateurs, ni les dossiers, ni les volumes.** Les paliers d'Exact comprennent un nombre fixe d'utilisateurs et de dossiers et facturent chaque supplément ; le palier Essentials ne peut pas être étendu du tout, et le nombre de factures est plafonné par palier. SORlean n'a ni licence par utilisateur, ni redevance par dossier, ni plafond de volume dans sa licence. La [page des coûts](/fr/cost) donne un exemple chiffré pour 25 personnes.
- **Des règles imposées à tout appelant.** Dans SORlean, un commercial ne voit que ses commandes, un client ne voit jamais un prix de revient et une facture validée ne se modifie plus, parce que la base de données refuse, que ce soit un écran, une intégration ou un agent qui demande. Exact impose ses règles dans sa propre application, et rien de ce que vous ajoutez à Exact ne peut changer cela.
- **Vous détenez les données et les règles.** Exact exporte vos données financières ; SORlean vous donne toute la base de données, plus les règles en SQL lisible, sous une licence ouverte. Changer d'intégrateur est une passation, pas une migration.
- **Plusieurs pays dans un seul système.** SORlean fait tourner côte à côte des sociétés en Belgique, en France, au Royaume-Uni, au Luxembourg et aux Pays-Bas, chacune avec son plan comptable et ses grilles de TVA, comme le montre la démo avec trois sociétés. Exact vend des éditions belge et néerlandaise.

## Les limites de SORlean à connaître

SORlean n'est pas un service hébergé et ne fait pas la paie. Les déclarations de TVA, les fichiers SEPA et les factures électroniques sont générés, pas transmis ; il n'y a ni relevé intracommunautaire, ni listing annuel des clients belge, ni Intrastat. Les flux bancaires passent par un seul prestataire PSD2 et se synchronisent à la demande, et les enregistrements d'information CODA ne sont pas lus. La localisation couvre cinq pays, et un comptable doit relire le pack avant d'y tenir une comptabilité légale. Chaque compte se place sur une seule ligne fixe des états, et la boutique en ligne est livrée avec un parcours de paiement de test plutôt qu'avec un prestataire de paiement. La liste complète est sur la [page des limites](/docs/limitations) (en anglais).

:::faq
### Peut-on garder Exact pour la comptabilité et faire tourner tout le reste sur SORlean ?
Vous le pouvez, et nous le déconseillons. SORlean passe ses propres écritures comptables : vous devriez donc soit les exporter vers Exact, soit tenir deux comptabilités, ce qui est le coût de rapprochement contre lequel ce site met en garde ailleurs. Passez la comptabilité dans SORlean une fois que le comptable a relu le pack de localisation, donnez-lui un accès en lecture seule, et gardez un seul système de référence.

### Notre comptable acceptera-t-il SORlean ?
Demandez-le-lui, faits en main. SORlean produit les états légaux et les déclarations de TVA dans les présentations officielles belge, française, britannique, luxembourgeoise et néerlandaise, avec le XML Intervat et les exports HMRC, tient une comptabilité en partie double qu'un comptable sait lire, et lui donne un accès en lecture seule à la comptabilité en direct plutôt qu'un export mensuel. La page des limites dit clairement ce qui est simplifié, et le pack doit être relu par un comptable avant que vous vous y fiiez.

### SORlean est-il moins cher qu'Exact Online ?
Pour le logiciel, toujours : SORlean est gratuit et Exact se paie par palier, par utilisateur supplémentaire et par dossier. Pour l'ensemble, dans l'exemple chiffré de la [page des coûts](/fr/cost), 25 personnes sur deux ans coûtent 86 000 £ sur une voie à licence par utilisateur avec la mise en place d'un intégrateur, et 51 480 £ sur SORlean aux conditions standard d'ADSYME : un démarrage à 5 000 £ avec une première version en deux semaines, 2 000 £ par mois pendant 24 mois à partir du deuxième mois, puis, à partir de la troisième année et sans engagement, 1 000 £ par mois en option, avec environ 20 £ d'hébergement par mois, et une année la plus chère inférieure au coût chargé d'un employé junior. Mettez vos propres chiffres dans le comparateur ; un abonnement commerce plus un abonnement comptabilité plus les utilisateurs supplémentaires, voilà la colonne à remplir.

### SORlean dépose-t-il notre déclaration de TVA comme le fait Exact ?
Il prépare la déclaration dans la présentation officielle et l'exporte, y compris le XML Intervat pour la Belgique et un export HMRC MTD pour le Royaume-Uni, et le dépôt se fait par vous ou par votre comptable sur le portail fiscal. Les pages d'Exact décrivent la préparation de la déclaration dans le produit ; vérifiez auprès d'Exact comment le dépôt fonctionne dans votre pays. Si le dépôt depuis le système compte pour vous, c'est une intégration avec le portail sur le même schéma, inscrite dans le périmètre du forfait.
:::

## Sources

- Exact, « Vergelijk alle prijzen van Exact voor Boekhouden » (Belgique), https://www.exact.com/benl/bedrijven/boekhouden/features-en-prijzen, vérifié en décembre 2026
- Exact, « Vergelijk features en prijzen van Exact voor Handel » (Belgique), https://www.exact.com/benl/bedrijven/handel/features-en-prijzen, vérifié en décembre 2026
- Exact, « Exact Online REST API - Reference documentation », https://start.exactonline.be/docs/HlpRestAPIResources.aspx, vérifié en décembre 2026
- SORlean, [Known limitations](/docs/limitations) et [Is SORlean the right foundation?](/docs/choosing) (en anglais), chiffres mesurés sur [Pourquoi posséder votre système de référence](/fr/why)

Vous avez repéré une erreur ? Dites-le-nous sur la [page de contact](/fr/contact) : nous corrigerons et mettrons la date à jour.
