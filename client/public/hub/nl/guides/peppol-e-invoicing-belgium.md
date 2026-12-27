# Peppol en e-facturatie in België: wat een kmo moet doen

Sinds 1 januari 2026 moet een Belgisch bedrijf dat een factuur stuurt naar een ander Belgisch bedrijf, die versturen als gestructureerde elektronische factuur via het Peppol-netwerk. Een pdf per e-mail telt niet meer. Deze gids zegt wat de verplichting is en voor wie ze geldt, wat een toegangspunt is en waarom u er een nodig hebt, hoe de fiscale aftrek voor de kost eruitziet, wat SORlean vandaag aanmaakt en wat niet, en welke vragen u aan elke softwareleverancier stelt voor u erop rekent.

## De verplichting

De e-facturatiesite van de federale overheid vat het in één zin samen: sinds 1 januari 2026 moeten alle Belgische btw-plichtige ondernemingen gestructureerde elektronische facturen gebruiken in hun onderlinge transacties. De facturen reizen rechtstreeks tussen de softwaresystemen van de twee bedrijven. Een pdf versturen per e-mail of via een platform volstaat niet.

Uit de officiële richtlijnen volgen vier punten.

- **Hebt u een Belgisch btw-nummer, dan geldt het voor u.** De grootte speelt geen rol; een eenmanszaak en een bedrijf van vijftig mensen vallen onder dezelfde regel.
- **Het gaat om facturen tussen Belgische btw-plichtige ondernemingen.** Facturen aan particulieren vallen er niet onder. Facturen aan overheden zijn al langer elektronisch, onder aparte regels.
- **Ontvangen telt evenveel als versturen.** Een bedrijf dat alleen aan consumenten verkoopt, moet toch gestructureerde facturen van zijn leveranciers kunnen ontvangen, en moet zijn systemen daarvoor aangepast hebben.
- **Het formaat is gestructureerd, volgens de Europese norm.** De standaard op het Belgische netwerk is Peppol BIS Billing 3.0, dat de Europese norm EN 16931 toepast. Een gestructureerde factuur is een bestand dat een machine leest, met de verkoper, de koper, de lijnen, de btw en de totalen in vaste velden, geen afbeelding van een factuur.

Adviseurs wijzen ook op boetes bij niet-naleving, met vaste bedragen die oplopen bij herhaling; de officiële site en uw boekhouder zijn de plaatsen om de actuele bedragen na te kijken. Het praktische risico voor de meeste kmo's is eenvoudiger: een klant van wie het systeem een gestructureerde factuur verwacht, verwerkt geen pdf, en de betaling blijft liggen.

## Wat een toegangspunt is

Peppol is een netwerk, geen product. Niemand stuurt een factuur "naar Peppol"; ze reist van de software van de verzender, via het toegangspunt van de verzender, naar het toegangspunt van de ontvanger, tot in de software van de ontvanger. De officiële richtlijnen vergelijken het met een telecomnetwerk: uw software maakt er beveiligd verbinding mee, en die van uw klant ook.

Een **toegangspunt** (access point) is de gecertificeerde dienstverlener die u aansluit. Het registreert uw Peppol-adres op het netwerk (in België meestal afgeleid van uw ondernemingsnummer), valideert elk document tegen de officiële regels voor het vertrekt, levert het af, volgt op of het toegekomen is, en ontvangt documenten die aan u gericht zijn. Bedrijven sluiten niet zelf aan op het netwerk; ze gaan via een dienstverlener.

Toegangspunten zijn een markt. Sommige zitten ingebouwd in boekhoudpakketten; andere zijn onafhankelijke diensten met een publieke prijs per document of per maand, vaak gratis bij lage volumes. De Belgische site houdt een lijst bij van conforme software, en OpenPeppol publiceert de gecertificeerde dienstverleners. Welk toegangspunt u gebruikt, is uw keuze, en het hoeft niet dat van uw softwareleverancier te zijn.

## De aftrek van 120 procent, tot eind 2027

Om de kost van de omschakeling te compenseren, voerde de overheid twee maatregelen in voor kmo's en zelfstandigen. De maatregel die de meeste bedrijven van 20 tot 50 mensen kunnen gebruiken: voor de belastbare tijdperken 2024 tot 2027 mogen kleine kmo's en zelfstandigen die met abonnementsformules werken, 120 procent van de uitgave voor facturatieprogramma's aftrekken. De gids van ADEBO voor Belgische kmo's leest de maatregel als een dekking van de kosten die rechtstreeks verbonden zijn aan de invoering van e-facturatie, zoals het softwareabonnement en de begeleiding, tot eind 2027. De tweede maatregel verhoogde de investeringsaftrek voor digitale investeringen naar 20 procent vanaf 1 januari 2025.

Twee kanttekeningen. De aftrek geldt voor de uitgave zelf, en uw boekhouder beslist wat voor uw bedrijf in aanmerking komt en of u als kleine kmo telt. En het venster sluit met het belastbaar tijdperk 2027, dus werk in 2026 en 2027 valt erbinnen en werk dat tot 2028 blijft liggen niet.

## Wat SORlean vandaag aanmaakt

SORlean genereert de gestructureerde factuur. Een geboekte klantenfactuur of creditnota kan in twee formaten aangemaakt worden:

- **Peppol BIS Billing 3.0**, het UBL-formaat dat het Belgische netwerk standaard gebruikt.
- **Factur-X**, het Cross Industry Invoice-formaat dat in Frankrijk en Duitsland gebruikt wordt, in het profiel van de Europese norm.

Het document bevat de verkoper en de koper met hun btw-nummers en Peppol-adressen. Voor een Belgisch bedrijf wordt het Peppol-adres afgeleid van het ondernemingsnummer tenzij u er zelf een instelt; voor andere landen van het btw-nummer. De lijnen dragen de Europese btw-categorieën en vrijstellingscodes. Het bestand wordt bewaard als bijlage bij de factuur en in de wachtrij gezet als document dat op verzending wacht, zodat er van elke aangemaakte factuur een spoor is met haar status. Een document dat niet geldig kan zijn, omdat een partij geen land of geen Peppol-adres heeft, of omdat een lijn meerdere taksen draagt, wordt geweigerd voor het opgebouwd wordt, met een boodschap die zegt wat u moet rechtzetten. De [pagina over invordering en e-facturatie](/docs/accounting-collections) (in het Engels) beschrijft dit alles, ook hoe u het aanroept.

## Wat SORlean niet doet

**Verzending.** SORlean stuurt het bestand niet over het netwerk, volgt de aflevering niet op en ontvangt de facturen van uw leveranciers niet. Het maakt het document aan en zet het in de wachtrij; een toegangspunt moet het oppikken. Dat is dezelfde grens als voor btw-aangiften en SEPA-betaalbestanden, die SORlean in de officiële formaten aanmaakt zodat u ze zelf oplaadt.

Er zijn twee manieren om die kloof te dichten. De eerste is het bestand downloaden en opladen in het portaal van een toegangspunt, wat werkt voor een bedrijf met enkele facturen per maand. De tweede is de wachtrij koppelen aan een toegangspunt, zodat elke geboekte factuur vanzelf vertrekt en elke inkomende leveranciersfactuur een ontwerp van leveranciersfactuur wordt. De [Peppol-uitbreidingsprompt](/docs/ext-peppol) beschrijft precies dat: een connector naar een gecertificeerd toegangspunt met gevalideerde verzending, afleverstatus, leveranciersfacturen ontvangen als ontwerpen, een weigering van dubbele leveranciersfacturen via welk kanaal ze ook binnenkomen, en de originelen ongewijzigd bewaard voor de wettelijke bewaartermijn. Ze stelt een toegangspunt voor om mee te beginnen, Belgisch, gratis bij lage volumes en met publieke prijzen daarboven, en ze is geschreven als een opdracht die uw implementatiepartner of een codeeragent uitvoert. Het toegangspunt factureert u rechtstreeks voor zijn dienst; het is een van de externe kosten die de [kostenpagina](/nl/cost) vermeldt als niet in het cijfer.

**Een hybride Factur-X-pdf.** SORlean maakt het Factur-X-gegevensbestand aan; het sluit het nog niet in de factuur-pdf in om het hybride bestand te maken dat Franse ontvangers soms verwachten.

**Andere wettelijke listings.** Er is vandaag geen intracommunautaire opgave, geen Belgische jaarlijkse klantenlisting en geen Intrastat. De [pagina met beperkingen](/docs/limitations) vermeldt ze onder boekhouding.

## Wat u aan een softwareleverancier vraagt

Of u nu met uw huidige leverancier praat, met een nieuwe of met een implementatiepartner, deze vragen scheiden de marketing van de feiten.

1. **Welk formaat maakt u aan?** Het antwoord moet Peppol BIS Billing 3.0 en de Europese norm noemen. "We sturen pdf's per e-mail" is geen antwoord.
2. **Kunnen we ontvangen, niet alleen versturen?** De verplichting geldt in beide richtingen, en een systeem dat een inkomende gestructureerde factuur niet kan omzetten in een ontwerp van leveranciersfactuur, laat uw boekhouder overtikken.
3. **Welk toegangspunt, en mogen we kiezen?** Sommige producten bundelen er een; andere laten u elke gecertificeerde dienstverlener koppelen. Een gebundeld toegangspunt is handig tot zijn prijzen veranderen.
4. **Wat gebeurt er met een geweigerde factuur?** Het netwerk of de ontvanger kan een document weigeren dat de validatie niet doorstaat. U moet weten wie dat te horen krijgt en hoe het rechtgezet wordt.
5. **Waar worden de originelen bewaard, en hoe lang?** De factuur zoals verstuurd of ontvangen is het wettelijke origineel en moet ongewijzigd bewaard blijven voor de bewaartermijn. Vraag waar het staat en of u het kunt meenemen.
6. **Wat kost het per document, en wat gebeurt er bij ons volume?** Per document, per maand of gebundeld in de prijs per gebruiker; elk is goed zolang u weet welk.
7. **Zijn de gegevens van ons?** De vraag die het meest telt op de dag dat u van systeem verandert; de gids over [wie uw bedrijfsgegevens bezit](/nl/guides/who-owns-your-data) zegt waarop u moet letten.

## Wat dit niet dekt

Deze gids gaat over de Belgische verplichting tussen ondernemingen. Frankrijk heeft zijn eigen kalender voor e-facturatie en e-rapportering, en andere landen bewegen op hun eigen tempo; een bedrijf dat in meerdere landen handelt, vraagt het best aan zijn boekhouder voor elk land apart. België heeft ook aangekondigd dat factuurgegevens vanaf 2028 bijna in realtime aan de belastingadministratie gerapporteerd worden, waarop een koppeling met een toegangspunt voorbereidt maar wat deze gids niet beschrijft. De lokalisatie van SORlean dekt België, Frankrijk, het Verenigd Koninkrijk, Luxemburg en Nederland, en een boekhouder kijkt het lokalisatiepakket best na voor het bedrijf er wettelijke boeken op bijhoudt. Niets op deze pagina is fiscaal advies.

:::faq
### Wij verkopen alleen aan consumenten. Moeten we iets doen?
Ja, aan de ontvangstkant. Uw leveranciers zijn verplicht u gestructureerde facturen te sturen, dus u hebt een Peppol-adres nodig en software of een dienst die ze kan ontvangen. De verzendverplichting geldt niet voor facturen aan particulieren.

### Kunnen we nog een tijdje pdf's blijven mailen?
Tussen Belgische btw-plichtige bedrijven niet: de verplichting geldt sinds 1 januari 2026, en het systeem van een klant kan een pdf weigeren. Veel bedrijven doen tijdens een overgang allebei: de gestructureerde factuur over het netwerk en een pdf per e-mail als kopie ter informatie. De gestructureerde is de factuur.

### Voldoet SORlean op zichzelf aan de verplichting?
Het maakt het conforme document aan en houdt er een spoor van bij, wat de helft van de verplichting is. De andere helft, versturen en ontvangen over het netwerk, vraagt een toegangspunt, door het bestand op te laden bij een toegangspunt of door de wachtrij te koppelen met de uitbreiding. Uw implementatiepartner zet dat op als deel van de afbakening, en de vergoeding van het toegangspunt staat daar los van.

### Is de aftrek van 120 procent de moeite om rond te plannen?
Voor een bedrijf dat enkele duizenden euro uitgeeft aan e-facturatiesoftware en begeleiding, verlaagt ze de nettokost merkbaar, en ze eindigt met het belastbaar tijdperk 2027. Vraag uw boekhouder om te bevestigen wat voor u in aanmerking komt; de regels zijn aan hem om te lezen, niet aan een softwareleverancier.

### Welk boekhoudprogramma ondersteunt Peppol in België?
De meeste Belgische boekhoud- en facturatiepakketten versturen en ontvangen intussen Peppol-facturen, via een ingebouwd toegangspunt of dat van een partner. De overheidssite einvoice.belgium.be houdt een lijst bij van conforme softwareoplossingen. Toets elk pakket aan de zeven vragen hierboven, te beginnen met of het ook ontvangt. SORlean maakt Peppol BIS Billing 3.0-facturen en -creditnota's aan en koppelt aan het toegangspunt dat u kiest.

### Kan ik gratis Peppol-facturen versturen?
Soms. Verschillende gecertificeerde toegangspunten zijn gratis bij lage volumes, en sommige boekhoudpakketten nemen het versturen op in hun abonnement. Hermes, het gratis overheidsplatform waarop sommige kleine bedrijven rekenden, is eind 2025 gesloten, en de overheid biedt geen gratis tool aan voor facturen tussen bedrijven. Voor facturen aan overheden kunt u een factuur met de hand invoeren in het Mercurius-portaal.

### Hoe werken creditnota's via Peppol?
In Peppol BIS Billing 3.0 is een creditnota een apart documenttype, geen negatieve factuur, en ze reist op dezelfde manier over het netwerk, meestal met een verwijzing naar de factuur die ze corrigeert. De verplichting geldt voor creditnota's zoals voor facturen. SORlean maakt van een geboekte creditnota hetzelfde gestructureerde bestand aan als van een factuur.

### Wat is Mercurius, en wat heeft het met Peppol te maken?
Mercurius is de elektronische postkamer van de Belgische overheden: het platform waarlangs ze hun facturen ontvangen. Het is aangesloten op Peppol, dus een factuur die via om het even welk toegangspunt over Peppol vertrekt, komt aan bij de overheidsinstantie aan wie ze gericht is. Via het webportaal kan een leverancier ook een factuur of creditnota met de hand invoeren zolang zijn software er nog geen kan aanmaken.

### Wij hebben een winkel met een kassasysteem. Wat moeten we doen?
Verkopen aan consumenten aan de kassa vallen buiten de verplichting. Vraagt een zakelijke klant een factuur, dan moet dat een gestructureerde Peppol-factuur zijn: de kassasoftware of het boekhoudpakket erachter maakt er een aan, of u maakt de factuur in uw facturatiesoftware in plaats van aan de kassa. Zoals elk bedrijf moet de winkel ook de Peppol-facturen van zijn leveranciers kunnen ontvangen.

### Wat is een Peppol-platform?
Meestal een toegangspunt, of software met een ingebouwd toegangspunt. Peppol zelf is een netwerk met gemeenschappelijke regels, geen platform waarop u inlogt; u sluit erop aan via een gecertificeerde dienstverlener, zoals het deel over toegangspunten beschrijft.
:::

## Bronnen

- FOD Financiën / einvoice.belgium.be, "Structured electronic invoices between companies are compulsory since 2026", https://einvoice.belgium.be/en/article/structured-electronic-invoices-between-companies-are-compulsory-2026, geraadpleegd in december 2026
- ADEBO, "ERP PME : le guide complet pour choisir le bon logiciel en Belgique" (november 2026), https://www.adebo.be/blog/les-conseils-adebo-1/erp-pme-le-guide-complet-pour-choisir-le-bon-logiciel-en-belgique-10, geraadpleegd in december 2026
- OpenPeppol, "Peppol certified service providers", https://peppol.org/members/peppol-certified-service-providers/, geraadpleegd in december 2026
- FOD BOSA / einvoice.belgium.be, "Mercurius: the electronic mail room for our public entities", https://einvoice.belgium.be/en/article/mercurius-electronic-mail-room-our-public-entities, geraadpleegd in december 2026
