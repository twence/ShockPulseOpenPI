# Conceptmail aan Raymond Coenders

**Onderwerp — Wil je de Shock Pulse-gegevens in Seeq controleren?**

Hoi Raymond,

We hebben de beschikbare OpenPi-historie vanaf maart 2016 via SQL Server gekoppeld aan Seeq. Wil je controleren of de trends overeenkomen met wat je in de installatie en in OpenPi ziet?

[Open de analyse in Seeq Workbench](https://twence.seeq.site/workbook/0F1FD286-C32E-7530-9528-721B0DEC0E39/worksheet/0F1FD286-C495-7360-ACA0-CCF462128F5A). De analyse opent op januari 2024. Voor lijn 1 en 2 zie je in totaal tien tellerstanden van succesvolle pulsen (Successful Cycles) en tien dagwaarden (SP/d), elk in een eigen grafiek.

Iedere ochtend om 05.15 uur Nederlandse tijd halen we de gegevens opnieuw op met zeven dagen overlap. Bij de eerste publicatie hebben we ruim een miljoen meetpunten gecontroleerd. Op 26 maart 2023 om 01.00 UTC hebben we voor zes signalen de meting weggelaten omdat er meerdere registraties waren. De brongegevens zijn bewaard. Ontbrekende waarden vullen we niet aan met nul.

Wil je het volgende testen?

1. **Installatie** — Kloppen lijn, positie en links/rechts voor alle generatoren?
2. **Meetwaarden** — Vergelijk voor beide lijnen een tellerstand en een dagwaarde met OpenPi. Kies ook een bekende stilstand of onderhoudsperiode.
3. **Tijd** — Vergelijk een bekende puls met de ketelgegevens op hetzelfde tijdstip. Als Seeq UTC toont, is de Nederlandse tijd één uur later in de winter en twee uur later in de zomer. Controleer ook een dag rond de klokwisseling.
4. **Procesanalyse** — Zet een teller naast bijvoorbeeld het drukverschil, de rookgastemperatuur en de ketelbelasting. Kun je het effect van een reiniging beoordelen? Welke signalen mis je nog?

Explosion Power berekent SP/d handmatig. Sommige reeksen lopen achter. We moeten nog bevestigen welke daggrens de leverancier gebruikt. Zou een dagwaarde op basis van de tellerstanden bruikbaar zijn als we rekening houden met tellerresets en ontbrekende metingen?

Wil je bij afwijkingen de signaalnaam, datum, tijd, tijdzone en de verwachte en getoonde waarde doorgeven? Een schermafbeelding helpt ook.

Alvast bedankt!

Met vriendelijke groet,

Ronald
