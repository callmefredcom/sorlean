# Bouwen, kopen, of vertrekken van een open fundament

Een bedrijf dat zijn tools ontgroeid is, staat voor een keuze die het meestal als twee opties voorgeschoteld kreeg: een pakket van de plank kopen of iets laten bouwen. Er is een derde, en die verandert de rekensom. Deze gids zet de drie naast elkaar op de acht vragen die ertoe doen, zegt wanneer elk het juiste antwoord is, en legt concreet uit wat "vertrekken van een fundament" betekent als dat fundament SORlean is.

## De klassieke keuze, en waarom ze wringt

Een pakket van de plank kopen is snel en bekend. U tekent, u configureert, u leidt op, u past het bedrijf aan aan het idee dat het pakket heeft van hoe een bedrijf werkt. De regels van uw bedrijf zitten in de code van de leverancier, elke persoon die toegang nodig heeft kost een licentie, en als het pakket iets niet doet, leeft u ermee of betaalt u voor een add-on die de regels van het pakket misschien niet deelt.

Iets laten bouwen is het omgekeerde. U krijgt precies wat u gevraagd hebt, en niets anders. Het team besteedt de eerste maanden aan dingen die elk bedrijf nodig heeft sinds de factuur bestaat: relaties, bestellingen, voorraad, dubbel boekhouden, btw, rechten, een geschiedenis van wijzigingen. Die onderdelen zijn moeilijk om goed te krijgen en niemand zal u ervoor bedanken. En dan vertrekt de ene ontwikkelaar die het resultaat begrijpt.

Beide wegen wringen omdat ze u allebei voor het verkeerde laten betalen. Van de plank betaalt u eeuwig voor software die grotendeels niet over u gaat. Op maat betaalt u één keer voor software die helemaal over u gaat, inclusief de tachtig procent die dat niet hoefde te zijn.

## De derde optie

Vertrek van een open fundament: een volledig systeem waarop uw bedrijf kan draaien, al gebouwd en getest, onder een licentie die u eigenaar maakt van uw kopie, en bouw alleen het deel dat eigen is aan uw bedrijf. Het fundament geeft u de tachtig procent; uw implementatiepartner bouwt de twintig.

Dat is wat SORlean is. De software is open source onder de MIT-licentie. Ze dekt relaties, verkoop, aankoop, voorraad, productie, boekhouding met wettelijke jaarrekeningen voor vijf landen, personeel, projecten, een kassa, een webshop en marketing, met elke regel afgedwongen in één PostgreSQL-databank die van het bedrijf is. Uw implementatiepartner voegt uw producten, uw regels en uw schermen toe, in gewone SQL die elke andere implementatiepartner kan lezen. De [waarom-pagina](/nl/why) zet op een rij waarvan u vertrekt.

## De drie opties naast elkaar

:::matrix Acht vragen, drie manieren om aan een bedrijfssysteem te komen
Vraag | Van de plank | Maatwerk | Open fundament (SORlean)
Tijd om te starten | weken | maanden | weken
Kost vooraf | laag tot gemiddeld | hoog | gemiddeld, afgebakend
Doorlopende kost | per gebruiker, groeit met het team | onderhoud van uw eigen code | werk, begrensd op een junior medewerker per jaar
Past bij uw bedrijf | u past zich eraan aan | exact | volledige kern, uw eigenheden toegevoegd
Wijzigingen | roadmap van de leverancier, of add-ons | van u, als de ontwikkelaar er nog is | van u, in leesbare SQL die elke implementatiepartner kan overnemen
Koppelingen en AI-agenten | via de connectoren van de leverancier | elk ervan is maatwerk | elke app en agent werkt op dezelfde databank onder dezelfde regels
Eigendom | u huurt de software, exporteert de gegevens | u bezit de code | u bezit de gegevens, de regels en de software
Risico | vastzitten, prijsverhogingen, geschrapte functies | afhankelijkheid van één persoon, de moeilijke delen slecht gedaan | een implementatiepartner kiezen, hosting draaien
:::

De kolommen zijn bewust kort. De rest van deze gids licht de rijen toe die de meeste keuzes beslissen: passen, wijzigingen en eigendom.

## Wanneer van de plank juist is

Koop een pakket wanneer uw bedrijf dicht bij het model van het pakket zit en u van plan bent zo te blijven. Een bedrijf dat standaardgoederen verkoopt in één land, met eenvoudige prijzen, zonder productie en zonder portaal, wordt goed bediend door een volwassen product, en de opleiding, de ondersteuning en de roadmap van de leverancier zijn de licenties waard. Koop een pakket wanneer niemand in of rond het bedrijf ooit een regel zal willen lezen of wijzigen. En koop een gespecialiseerd product wanneer de nood één functie is: facturatie voor een zelfstandige, een helpdesk, loonadministratie. Een volledig bedrijfssysteem is meer dan die taak nodig heeft.

De [keuzegids](/docs/choosing) (in het Engels) in de documentatie zegt hetzelfde van de andere kant: wanneer u beter iets anders kiest.

## Wanneer maatwerk juist is

Bouw van nul wanneer het bedrijf zelf de software is: een productbedrijf waarvan het gegevensmodel zijn concurrentievoordeel is en niets gemeen heeft met bestellingen en facturen, of een bedrijf waarvan de wettelijke of technische beperkingen elk fundament verbieden dat het niet zelf geschreven heeft. Bouw wanneer u een technisch team hebt dat blijft, en wanneer de standaardonderdelen, boeken, btw, voorraad, rechten, echt niet nodig zijn. Die laatste voorwaarde is zeldzamer dan ze klinkt. De meeste bedrijven die aan maatwerk beginnen, ontdekken de standaardonderdelen in maand drie.

## Wanneer een open fundament juist is

Vertrek van een fundament wanneer uw bedrijf de standaardonderdelen heeft en daarbovenop iets eigens. Een groothandel met klantspecifieke prijzen en een portaal. Een producent met een eigen manier om werkorders te plannen. Een dienstverlener die per mijlpaal factureert op een manier die geen enkel pakket ondersteunt. Een winkel met een kassa en een webshop die één voorraad moeten delen.

Vertrek van een fundament wanneer meerdere programma's aan dezelfde gegevens komen: een webclient, een webshop, een app op de smartphone voor het magazijn, een koppeling met een vervoerder, een AI-assistent. Regels in de databank betekenen dat geen van hen er een kan vergeten.

Vertrek van een fundament wanneer eigendom telt: wanneer u wilt dat de gegevens, de regels en de software van u zijn, in een standaarddatabank die u met één opdracht kopieert, onder een licentie die u laat vertrekken. De gids over [wie uw bedrijfsgegevens bezit](/nl/guides/who-owns-your-data) gaat in op wat dat betekent bij een vertrek.

En vertrek van een fundament wanneer u AI wilt gebruiken om te bouwen en om te werken. Een codeeragent die de regels van het project meekrijgt, kan het systeem uitbreiden in de stijl van het project zelf; een agent die tijdens het werk een afgebakende sleutel krijgt, kan het bedrijf bedienen onder dezelfde regels als een mens. Allebei zijn moeilijker op een product dat u niet kunt lezen en op maatwerkcode die niemand gedocumenteerd heeft.

## Wat "vertrekken van een fundament" concreet betekent

Vier dingen, in de volgorde waarin ze gebeuren.

**Een volledig bedrijfssysteem op dag één.** Installeer SORlean, laad uw bedrijf in, en u hebt relaties, offertes en bestellingen, leveringen en voorraad, aankooporders en leveranciersfacturen, facturen en het grootboek, btw, bankafpunting, werknemers en verlof, projecten en uren, een kassa en een webshop, elk met zijn hoofdflow van begin tot eind getest. Het demobedrijf, Northwind, toont dat alles met een jaar geschiedenis; [de twaalf scenario's](/#try) nemen u mee door de delen die voor een zaakvoerder tellen.

**Bouw alleen wat van u is.** De implementatie is een afbakening: uw rekeningstelsel en btw-codes, uw producten en prijslijsten, de velden die uw records nodig hebben, de regels die eigen zijn aan u, de schermen waarin uw mensen werken, de koppelingen met uw bank, uw webshop en uw leveranciers. Veel daarvan vraagt helemaal geen technisch werk: eigen velden worden aangegeven en gecontroleerd door de databank, workflows met goedkeuringen zijn rijen in plaats van code, prijsregels zijn gegevens. Wat wel werk vraagt, is een tabel, een regel en een test. De [implementatierecepten](/docs/recipes) tonen er acht die vaak voorkomen, van een leveranciersgoedkeuring tot het uitlenen van materiaal aan klanten.

**In gewone SQL die elke implementatiepartner kan lezen.** De regels staan in de databank als leesbare functies en beperkingen, met een commentaar bij elke tabel en elke kolom. Een nieuwe implementatiepartner, of een nieuwe ontwikkelaar bij dezelfde, opent het schema en ziet wat het bedrijf afdwingt en waarom. Er is geen eigen runtime om te leren en geen leverancier om het aan te vragen. De [schemareferentie](/docs/schema) wordt gegenereerd uit de live databank, dus ze toont altijd wat er echt staat.

**Met AI-codeeragenten die de regels op dag één meekrijgen.** De repository levert zijn eigen instructies voor codeeragenten mee: waar alles staat, wat gegenereerd wordt, wat nooit verandert, waarvoor een persoon moet goedkeuren, en wat "klaar" betekent. Claude Code, Codex, Cursor en andere lezen ze voor hun eerste wijziging, zodat de eerste bijdrage van een agent er al uitziet als de rest van de code: logica in SQL, contract opnieuw gegenereerd, tests en documentatie bijgewerkt. De [prompts voor codeeragenten](/docs/agent-prompts) bevatten een basisprompt, taakprompts voor de gangbare klussen en een reviewprompt, plus een promptbouwer die de eerste schrijft vanuit een beschrijving van uw bedrijf. Uw implementatiepartner gebruikt ze; uw eigen technische medewerker later ook.

## Wat de fundamentroute van u vraagt

Een implementatiepartner kiezen, en de gids over [een implementatiepartner kiezen](/guides/choosing-an-implementer) (in het Engels) zegt hoe. Hosting draaien: een beheerde PostgreSQL-databank en een kleine server, op een account die van u is, die uw implementatiepartner opzet en opvolgt. Het nazicht door een boekhouder van het lokalisatiepakket voor de boeken live gaan. En een afbakening die beslist is voor het werk begint, want de meest voorkomende manier waarop een systeemproject uit de hand loopt, is pas beslissen wat het moet doen nadat het werk begonnen is. De [kostenpagina](/nl/cost) zet cijfers op dit alles en laat u ze wijzigen.

## Wat dit niet dekt

SORlean is geen gehoste dienst en geen afgewerkt pakket waaraan u zich aanpast: de schermen bestaan en zijn getest, maar de verwachting is dat uw implementatiepartner de schermen vormgeeft of genereert die uw mensen nodig hebben. Het doet geen loonadministratie. Btw-aangiften, SEPA-bestanden en e-facturen worden aangemaakt zodat u ze verstuurt, niet verzonden. Lokalisatie bestaat voor België, Frankrijk, het Verenigd Koninkrijk, Luxemburg en Nederland. Het is eerst en vooral een databank, dus een organisatie die geen beheerde PostgreSQL kan draaien of kopen, kiest beter iets anders. FIFO wordt gewaardeerd als gemiddelde kostprijs, er is geen capaciteitsplanning, kits worden bij verkoop niet uitgesplitst, en de webshop komt met een testbetaalflow in plaats van een betaalprovider. De volledige lijst staat op de [pagina met beperkingen](/docs/limitations).

:::faq
### Is een open fundament gewoon maatwerk met een voorsprong?
In zekere zin wel: u eindigt als eigenaar van een systeem op maat van uw bedrijf. Het verschil is wat u niet hebt moeten bouwen en bewijzen. Boeken die kloppen, voorraad die reserveert, rechten die standhouden voor elke toepassing, een geschiedenis van elke wijziging: dat zijn de delen die maanden kosten en die maatwerkprojecten als eerste fout doen. Op een fundament zijn ze klaar, getest en gedocumenteerd voor uw afbakening begint.

### Wat als het fundament iets niet doet wat wij nodig hebben?
Dan wordt het gebouwd, op dezelfde plaats en op dezelfde manier als al de rest, door uw implementatiepartner of een codeeragent met de regels van het project. Omdat het fundament open en leesbaar is, is "doet het nog niet" een punt in de afbakening in plaats van een doodlopende straat. Als het ontbrekende deel centraal staat in uw bedrijf en ver afligt van wat een bedrijfssysteem doet, kan maatwerk alsnog de betere route zijn.

### Betekent gratis software dat niemand er verantwoordelijk voor is?
De software is open source en wordt publiek onderhouden; uw implementatiepartner is verantwoordelijk voor uw installatie, de hosting, de upgrades en de delen die voor u gebouwd zijn. ADSYME verbindt zich ertoe dat dat werk nooit meer kost per jaar dan een junior medewerker, met ondersteuning van seniorniveau. Gaat u uit elkaar, dan kan een andere implementatiepartner alles lezen wat de eerste gedaan heeft.

### Wat is het verschil met een pakket dat ook open source is?
Verschillende pakketten zijn open source, en voor een bedrijf dat in hun model past, zijn ze een goede keuze. Het verschil dat SORlean claimt, is waar de regels staan. In een pakket staan de regels in de code van de toepassing, dus een tweede toepassing of een agent moet u vertrouwen dat ze die respecteert. In SORlean staan ze in de databank, dus niets wat aan de gegevens komt, kan ze omzeilen. De [keuzegids](/docs/choosing) vergelijkt de aanpakken zonder producten te noemen.
:::
