# Hoe u een bedrijf van 20 tot 50 mensen in één systeem runt

Zaakvoerders van bedrijven van die grootte stellen dezelfde vraag, in dezelfde woorden: "Waarom kan ik mijn hele zaak niet op één plaats zien?" Deze gids beantwoordt ze. Op het einde weet u welke acht dingen één systeem moet dekken, waarom ze bij elkaar horen, aan welke tekenen u merkt dat u uw huidige tools ontgroeid bent, wat "één systeem" betekent als de regels in de databank zitten in plaats van in een toepassing, en hoe u dat alles in een paar minuten in de demo aan het werk ziet.

## De vraag, in de woorden van de zaakvoerder

Het gebeurt meestal op een vrijdag. Een klant vraagt of zijn bestelling al verstuurd is. Verkoop zegt ja, het magazijn zegt morgen, de factuur is al vertrokken. Niemand liegt; elk van hen leest een andere tool. De zaakvoerder wil één antwoord en krijgt het niet zonder drie telefoontjes.

Het probleem zijn niet de mensen, en zelden de tools afzonderlijk. Het boekhoudpakket doet zijn werk; het voorraadblad wordt netjes bijgehouden; het CRM heeft elk contact. Het probleem is dat elke tool zijn eigen versie van dezelfde feiten bijhoudt, en dat niets ze dwingt om overeen te komen. De klant, de bestelling, de levering en de factuur zijn vier registraties van één gebeurtenis, bijgehouden op vier plaatsen.

## De acht dingen die één systeem moet dekken

Een bedrijf van 20 tot 50 mensen doet ruwweg acht soorten werk met gegevens. Eén systeem moet ze alle acht dekken, omdat het ene het andere voedt.

1. **Relaties.** Klanten, leveranciers, de mensen bij elk van hen, hun adressen, hun btw-nummers, hun betalingsvoorwaarden. Al de rest verwijst naar een relatie.
2. **Offertes en bestellingen.** Wat u aangeboden hebt, waarmee de klant akkoord ging, tegen welke prijs, te leveren wanneer. Een bestelling is een belofte, en de rest van het bedrijf werkt om ze na te komen.
3. **Voorraad.** Wat op het rek ligt, wat gereserveerd is voor bevestigde bestellingen, wat onderweg is van leveranciers, waar het ligt. Voor een dienstverlener gaat het om tijd en mensen in plaats van goederen, maar de vraag is dezelfde: wat kunnen we nog beloven?
4. **Aankoop.** Wat u aan leveranciers gevraagd hebt, wat ze bevestigd hebben, wat toegekomen is, wat ze gefactureerd hebben. De voorraad komt hierlangs binnen; de helft van de kostprijs van uw goederen ook.
5. **Facturatie en de boeken.** De factuur, de betaling, de btw, het grootboek. Elke andere activiteit eindigt hier, en de fiscus en de bank beoordelen u erop.
6. **Mensen.** Wie hier werkt, onder welk contract, wanneer met verlof, met welke onkosten. Mensen zijn de grootste kostenpost en de post met de meeste regels eraan.
7. **Projecten of productie.** Het werk zelf: een project met mijlpalen en uren voor een dienstverlener, een stuklijst en werkorders voor een producent. Hier wordt de belofte uit de bestelling waargemaakt.
8. **De winkel.** De kassa, de webshop, of allebei: de plaatsen waar een klant koopt zonder verkoper. Ze moeten verkopen uit dezelfde catalogus en dezelfde voorraad als iedereen.

Niet elk bedrijf heeft alle acht nodig vanaf dag één. Een groothandel heeft geen productie; een bureau heeft geen winkel. Maar elk bedrijf heeft er minstens vijf, en die vijf hangen aan elkaar.

## Waarom ze bij elkaar horen

Neem één gebeurtenis en volg ze. Een klant bevestigt een bestelling van twintig stoelen. In één systeem reserveert die bevestiging twintig stoelen in het magazijn, maakt ze de levering aan en maakt ze de bestelling factureerbaar. Wanneer het magazijn verstuurt, verandert de geleverde hoeveelheid op de bestelling. Wanneer de factuur opgemaakt wordt, neemt ze de geleverde lijnen, de afgesproken prijzen en het btw-stelsel van de klant. Wanneer de betaling van de bank binnenkomt, wordt ze afgepunt tegen de factuur en daalt het saldo van de klant.

In losse tools is elk van die stappen iemand die cijfers overtikt van het ene scherm naar het andere. Elke kopie is een kans om te laat te zijn, fout te zijn, of overgeslagen te worden. De bestelling zegt twintig, de levering zegt achttien, de factuur zegt twintig, en niemand merkt het tot de klant het merkt.

De acht domeinen horen bij elkaar omdat de feiten ertussen reizen. Een systeem dat ze alle acht bevat, kan de volgende stap laten volgen uit de vorige zonder dat iemand iets overtikt. Een verzameling tools kan dat niet, hoe goed elke tool op zich ook is.

## De tekenen dat u uw losse tools ontgroeid bent

U hebt geen consultant nodig om te horen wanneer het tijd is. Het bedrijf zegt het u.

- Hetzelfde gegeven wordt op meer dan één plaats ingetikt: de prijs in de offerte en in de factuur, de levering in het voorraadblad en in het bestelboek.
- Er bestaan twee versies van een rekenblad en een discussie over welke de juiste is.
- U kent uw marge via de boekhouder, weken nadat de maand afgesloten is.
- Een klant kreeg voorraad beloofd die u niet had, of werd twee keer gefactureerd, of helemaal niet.
- Een nieuwe collega heeft dagen nodig om te weten waar alles staat, omdat de kennis in hoofden en mailboxen zit.
- Iemand houdt een "schaduwblad" bij omdat de officiële tool niet kan bevatten wat hij nodig heeft.
- U kunt niet antwoorden op "welke klanten zijn ons het meest verschuldigd?" zonder iemand een rapport te laten bouwen.

Herkent u er drie, dan is de vraag niet meer of u verandert, maar waarnaar. De gids over [rekenbladen achterlaten zonder te verliezen wat werkt](/nl/guides/leaving-spreadsheets) beschrijft de praktische weg.

## Wat "één systeem" betekent als de regels in de databank zitten

Dit is het deel dat kopers zelden te horen krijgen. "Eén systeem" wordt meestal begrepen als één toepassing: één login, één menu, één leverancier. Dat is één manier om het te doen, en ze heeft een prijs. De regels van uw bedrijf, wie een bestelling mag bevestigen, wanneer een factuur nog gewijzigd mag worden, wat een klant mag zien, belanden in de software van de leverancier. Verander van software en de regels gaan mee. Voeg een tweede toepassing toe, een webshop of een AI-tool, en elk daarvan moet u vertrouwen dat het regels respecteert die het niet kan zien.

SORlean geeft er een andere betekenis aan. Eén systeem betekent één plaats waar de feiten en de regels leven: een standaard PostgreSQL-databank die van het bedrijf is. Elke toepassing werkt op die databank en is gebonden aan haar regels. Een verkoper ziet zijn eigen bestellingen omdat de databank hem alleen die rijen toont, welk scherm hij ook gebruikt. Een geboekte factuur kan niet gewijzigd worden omdat de databank weigert, niet omdat een knop grijs staat. Een klant die inlogt op zijn portaal ziet uw kostprijzen niet, omdat die kolommen voor hem niet bestaan.

De praktische gevolgen voor een zaakvoerder zijn er drie. Ten eerste kunt u meerdere toepassingen hebben, de webclient, een kassa, een webshop, een app op de smartphone voor het magazijn, een AI-assistent, en ze komen allemaal overeen, omdat ze allemaal dezelfde feiten lezen en schrijven onder dezelfde regels. Ten tweede kunt u er eender welke vervangen zonder aan de regels te raken. Ten derde krijgt een AI-agent precies dezelfde behandeling als een mens: het is een gebruiker met rechten, en de databank weigert hem wat ze iedereen weigert. De [waarom-pagina](/nl/why) zet het argument en de cijfers op een rij, en [hoe het gebouwd is](/docs/architecture) (in het Engels) legt het mechanisme uit voor wie het wil weten.

## Vier manieren om er te komen, naast elkaar

:::matrix Vijf eigenschappen waar een zaakvoerder naar moet vragen, vier manieren om het bedrijf te runnen
Eigenschap | Rekenbladen | Losse apps | Een pakket, per gebruiker | SORlean
Eén registratie van elk feit, gedeeld door elke afdeling | no | no | yes | yes
De volgende stap volgt uit de vorige zonder overtikken | no | partial | yes | yes
Regels afgedwongen welke toepassing iemand ook gebruikt | no | no | partial | yes
U bezit de gegevens en de regels en kunt ermee vertrekken | partial | partial | partial | yes
Geen vergoeding per persoon, nu niet en niet als het team groeit | yes | no | no | yes
:::

Een woord over elke kolom. Rekenbladen zijn gratis en flexibel en hebben helemaal geen regels. Losse apps doen elk één ding goed en laten de verbindingen over aan mensen. Een pakket geeft één registratie en één flow, met de regels in de code van de leverancier en een vergoeding voor elke persoon die toegang nodig heeft. SORlean geeft één registratie en één flow, met de regels in een databank die van u is en zonder gebruikerslicenties.

## Hoe een dag eruitziet

's Morgens: de verkoopverantwoordelijke opent de lijst met bestellingen en ziet de hele pijplijn van het bedrijf; een verkoper opent dezelfde lijst en ziet alleen de zijne. Een offerte wordt bevestigd; het magazijn ziet een nieuwe levering om te picken, met de voorraad al gereserveerd. 's Middags: de goederen van een leverancier komen toe en worden gescand; de ontvangen hoeveelheid op de aankooporder wordt bijgewerkt en de leveranciersfactuur kan ervan opgemaakt worden. In de namiddag: de boekhouder importeert het bankuittreksel, punt de betalingen af tegen de facturen en ziet wie nog moet betalen. De personeelsverantwoordelijke keurt een verlofaanvraag goed; de notities over de loonsverhoging op een contract blijven onzichtbaar voor al de rest. 's Avonds: de zaakvoerder vraagt aan de assistent "welke klanten zijn ons het meest verschuldigd?" en krijgt het antwoord uit de boeken, onder zijn eigen rechten, met de zoekopdracht erbij.

Niets daarvan vraagt dat iemand iets overtikt, en niets ervan hangt af van welk scherm iemand gebruikt heeft.

## Hoe u het in de demo ziet

De demo is een echt bedrijf, Northwind, een Belgische verdeler van kantoormeubelen en IT-materiaal met een Franse en een Britse dochter en een jaar geschiedenis. U kunt inloggen als negen verschillende mensen en niets wat u doet kan het stukmaken.

- Log in als [Sam](/app/signin?as=sam&tour=rls&next=/app/r/sales/sales_orders), een verkoper, en open de bestellingen. Log daarna in als Maria, de verkoopverantwoordelijke, en open dezelfde lijst: meer rijen, hetzelfde scherm.
- Bevestig als Sam een offerte in ontwerp en zie een levering verschijnen in een magazijn waarop Sam geen rechten heeft. Eén actie zette verkoop en voorraad samen in beweging.
- Log in als [Margaret bij Globex](/app/signin?as=globex&tour=portal&next=/app/r/sales/sales_orders), een klant, en zoek een kostprijs. Er is er geen te vinden.
- Log in als [Olivia](/app/signin?as=admin&tour=companies&next=/app/r/accounting/journal_entries), de beheerder, en wissel tussen de drie vennootschappen: drie landen, drie rekeningstelsels, één systeem.
- Log in als [Maria](/app/signin?as=maria&tour=assistant&next=/app/assistant) en stel de assistent een vraag over de boeken.

De twaalf scenario's staan [op de startpagina](/#try). Begint u liever met uw eigen bedrijf dan met Northwind, dan maakt de [installatiewizard](/app/setup?preset=full) er in een paar minuten een aan met de modules die u kiest.

## Wat dit niet dekt

SORlean doet geen loonadministratie; het domein mensen stopt bij contracten, verlof, aanwezigheden en onkosten, en de lonen blijven bij uw sociaal secretariaat of uw boekhouder. Btw-aangiften, SEPA-betaalbestanden en e-facturen worden aangemaakt zodat u ze zelf verstuurt; het systeem verzendt ze niet zelf. Lokalisatie bestaat voor België, Frankrijk, het Verenigd Koninkrijk, Luxemburg en Nederland. Het is geen gehoste dienst: u of uw implementatiepartner draait het op hosting die u beheert. De schermen bestaan en zijn getest, maar de meeste bedrijven krijgen schermen op maat van hun eigen werk. FIFO wordt gewaardeerd als gemiddelde kostprijs, er is geen capaciteitsplanning, en de webshop komt met een testbetaalflow in plaats van een betaalprovider. De volledige lijst staat op de [pagina met beperkingen](/docs/limitations).

:::faq
### Moeten we alles in één keer verhuizen?
Nee, en de meeste bedrijven doen dat beter niet. Begin met het domein dat het meest pijn doet, meestal bestellingen en voorraad of facturatie, en laat de andere tools ernaast draaien. Omdat elk domein in SORlean dezelfde relaties en producten deelt, sluit elk domein dat u later toevoegt aan bij wat er al is, zonder tweede migratie.

### Wij zijn een dienstverlener zonder voorraad. Geldt "één systeem" dan nog?
Ja. Voor een dienstverlener worden de acht domeinen: relaties, offertes en bestellingen, projecten en uren, aankoop van onderaannemers, facturatie vanuit tijd, mensen en de boeken. De flow is dezelfde: een bevestigde bestelling opent een project, geregistreerde uren worden factuurlijnen, de factuur komt in het grootboek. De [voorinstelling diensten](/app/setup?preset=services) van de installatiewizard start een bedrijf op die manier.

### Wat is het verschil met een pakket kopen?
Een pakket geeft u ook één registratie en één flow. De verschillen zijn waar de regels staan en wat u betaalt. In een pakket staan de regels in de code van de leverancier en kost elke persoon die toegang nodig heeft een licentie. In SORlean staan de regels in een databank die van u is, leesbaar voor elke implementatiepartner, en is de software gratis: u betaalt voor het werk om ze op uw bedrijf af te stemmen. De [kostenpagina](/nl/cost) heeft een uitgewerkt voorbeeld.

### Wie draait het van dag tot dag?
Uw mensen gebruiken het zoals elk ander bedrijfssysteem. Iemand met technische kennis, uw implementatiepartner of uw eigen IT-verantwoordelijke, host het, houdt de back-ups bij en voert de upgrades uit. Dat is dezelfde regeling als vandaag voor uw boekhoudpakket en uw website, met één verschil: de gegevens en de regels zijn van u, in een standaarddatabank, en van partner veranderen is een overdracht, geen migratie.
:::
