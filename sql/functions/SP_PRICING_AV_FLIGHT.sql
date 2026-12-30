/* Db2 LUW / SQL PL. Der Name entspricht der hochgeladenen Definition.
   Ausfuehrung im Anwendungsschema mit dem Db2 CLP:
   db2 -td@ -vf SP_PRICING_AV_FLIGHT1_korrigiert.sql
   Bei direkter Uebergabe als einzelnes Statement das letzte @ weglassen.
   Diese Datei enthaelt nur die Definition, keinen automatischen CALL.

   Gleiche Schnittstelle, 17 IN-Parameter, 24 Spalten.
   IN_EXPORT_ONLY bleibt wie im Original ohne Filterwirkung.
   Datumsbereich wie bisher auf LEGDAY. Bei Nachtfluegen muss der
   Bereich alle gewuenschten Legtage enthalten.
*/
CREATE OR REPLACE PROCEDURE SP_PRICING_AV_FLIGHT1 (
    IN IN_TOCODE VARCHAR(5) DEFAULT ''
    , IN IN_DEPAIRPORTCODE VARCHAR(5) DEFAULT ''
    , IN IN_ARRAIRPORTCODE VARCHAR(5) DEFAULT ''
    , IN IN_PRICEDATEFROM VARCHAR(10)
    , IN IN_PRICEDATETO VARCHAR(10)
    , IN IN_NRADULTS INTEGER DEFAULT 2
    , IN IN_CHDDOB1 VARCHAR(10) DEFAULT ''
    , IN IN_CHDDOB2 VARCHAR(10) DEFAULT ''
    , IN IN_CHDDOB3 VARCHAR(10) DEFAULT ''
    , IN IN_CHDDOB4 VARCHAR(10) DEFAULT ''
    , IN IN_IGNORE_XX INTEGER DEFAULT 0
    , IN IN_IGNORE_RQ INTEGER DEFAULT 0
    , IN IN_IGNORE_PRICE0 INTEGER DEFAULT 1
    , IN IN_CURRENTDATE VARCHAR(10) DEFAULT ''
    , IN IN_FLIGHTKEY VARCHAR(20) DEFAULT ''
    , IN IN_CURRENCY VARCHAR(3) DEFAULT 'CHF'
    , IN IN_EXPORT_ONLY INTEGER DEFAULT 1
    )
LANGUAGE SQL
DYNAMIC RESULT SETS 1

P1:

BEGIN
    DECLARE cursor1 CURSOR WITH RETURN
    FOR
    WITH FLUEGE AS
    (
        /* Die bisherigen MAX-Werte vor den Leg-JOINs bilden.
           Genau eine Kopfzeile je Veranstalter und Flugschluessel. */
        SELECT F.TOCODE, F.FLIGHTKEY
            , MAX(F.DEP) AS DEP
            , MAX(F.ARR) AS ARR
            , MAX(F.CARRIER) AS CARRIER
            , MAX(F.FLIGHTNR) AS FLIGHTNR
            , MAX(F.CLASS) AS CLASS
            , MAX(F.CLASSDESC) AS CLASSDESC
            , MAX(F.SEATCLASS) AS SEATCLASS
            , MAX(F.SEATCLASSNR) AS SEATCLASSNR
            , MAX(F.DESTINATIONCODE) AS DESTINATIONCODE
            , MAX(F.PASSIVE) AS PASSIVE
            , MAX(F.PASSIVEFROMDATE) AS PASSIVEFROMDATE
            , MAX(F.MULTILEG) AS MULTILEG
            , MAX(F.DEPGMTOFFSET) AS DEPGMTOFFSET
            , MAX(F.ARRGMTOFFSET) AS ARRGMTOFFSET
            , MAX(F.CO2E) AS CO2E
        FROM TOOFLIGHT F
        WHERE F.TOCODE = COALESCE(IN_TOCODE, '')
          AND F.DEP = COALESCE(NULLIF(IN_DEPAIRPORTCODE, ''), F.DEP)
          AND F.ARR = COALESCE(NULLIF(IN_ARRAIRPORTCODE, ''), F.ARR)
          AND F.FLIGHTKEY = COALESCE(NULLIF(IN_FLIGHTKEY, ''), F.FLIGHTKEY)
          AND (F.PASSIVE IS NULL OR F.PASSIVE = 0
               OR (F.PASSIVE = 1 AND F.PASSIVEFROMDATE > CURRENT DATE))
        GROUP BY F.TOCODE, F.FLIGHTKEY
    ),
    LEGTAGE AS
    (
        SELECT DISTINCT D.TOCODE, D.FLIGHTKEY, D.FLIGHTDAY,
               D.LEGKEY, D.LEGDAY, D.POS
        FROM TOOFLIGHTLEGDAY D
        WHERE D.TOCODE = COALESCE(IN_TOCODE, '')
          AND D.LEGDAY BETWEEN CAST(IN_PRICEDATEFROM AS DATE)
                           AND CAST(IN_PRICEDATETO AS DATE)
          AND EXISTS (SELECT 1 FROM FLUEGE F
                      WHERE F.TOCODE = D.TOCODE AND F.FLIGHTKEY = D.FLIGHTKEY)
    ),
    LEGS AS
    (
        /* Die Strecke eines Legs kann von der Gesamtstrecke abweichen.
           CO2E allein darf kein zweites kostenpflichtiges Leg erzeugen.
           Bei einem eindeutigen Wert hat dieser Vorrang vor NULL.
           Widerspruechliche Werte auf zwei Dezimalstellen ergeben NULL. */
        SELECT L.TOCODE, L.FLIGHTKEY, L.LEGKEY, L.DEP, L.ARR,
               L.CARRIER, L.FLIGHTNR, L.CHECKINMINBEFOREDEP, L.CHECKINTIMEDEV,
               L.CLASS, L.CLASSDESC, L.SEATCLASS, L.SEATCLASSNR,
               CASE WHEN MIN(DECIMAL(L.CO2E,15,2)) = MAX(DECIMAL(L.CO2E,15,2))
                    THEN MAX(DECIMAL(L.CO2E,15,2)) END AS CO2E
        FROM TOOFLIGHTLEG L
        WHERE L.TOCODE = COALESCE(IN_TOCODE, '')
          AND L.FLIGHTKEY = COALESCE(NULLIF(IN_FLIGHTKEY, ''), L.FLIGHTKEY)
        GROUP BY L.TOCODE, L.FLIGHTKEY, L.LEGKEY, L.DEP, L.ARR,
                 L.CARRIER, L.FLIGHTNR, L.CHECKINMINBEFOREDEP, L.CHECKINTIMEDEV,
                 L.CLASS, L.CLASSDESC, L.SEATCLASS, L.SEATCLASSNR
    ),
    KONTINGENTE AS
    (
        SELECT DISTINCT A.TOCODE, A.ITEMKEY, A.ALLOTDATE,
               A.DEPTIME, A.ARRTIME, A.ARRTIMEDEV, A.CARRIER, A.FLIGHTNR,
               A.CHECKINMINBEFOREDEP, A.CHECKINTIMEDEV
        FROM TOOALLOTMENTS A
        WHERE A.TOCODE = COALESCE(IN_TOCODE, '')
          AND A.ITEMTYPE = 'F'
          AND A.ALLOTDATE BETWEEN CAST(IN_PRICEDATEFROM AS DATE)
                              AND CAST(IN_PRICEDATETO AS DATE)
    ),
    LEGDATEN AS
    (
        SELECT D.TOCODE, D.FLIGHTKEY, D.FLIGHTDAY, D.LEGKEY, D.LEGDAY, D.POS,
               L.DEP, L.ARR, L.CLASS, L.CLASSDESC, L.SEATCLASS, L.SEATCLASSNR,
               L.CO2E,
               CASE WHEN L.LEGKEY IS NULL OR A.ITEMKEY IS NULL
                    THEN 1 ELSE 0 END AS FEHLT,
               COALESCE(NULLIF(A.CARRIER, ''), L.CARRIER) AS CARRIER,
               COALESCE(NULLIF(A.FLIGHTNR, ''), L.FLIGHTNR) AS FLIGHTNR,
               COALESCE(NULLIF(A.CHECKINMINBEFOREDEP, 0),
                        L.CHECKINMINBEFOREDEP) AS CHECKINMINBEFOREDEP,
               COALESCE(NULLIF(A.CHECKINTIMEDEV, 0),
                        L.CHECKINTIMEDEV) AS CHECKINTIMEDEV,
               CAST(TIMESTAMP(D.LEGDAY, A.DEPTIME) AS CHAR(26)) AS DEPTS,
               CAST(TIMESTAMP(A.ALLOTDATE + A.ARRTIMEDEV DAYS,
                              A.ARRTIME) AS CHAR(26)) AS ARRTS,
               CASE WHEN L.LEGKEY IS NOT NULL AND A.ITEMKEY IS NOT NULL THEN
                   FUNC_FLIGHTPRICING(
                       L.TOCODE, L.LEGKEY, D.LEGDAY,
                       COALESCE(CAST(NULLIF(IN_CURRENTDATE, '') AS DATE), CURRENT DATE),
                       IN_NRADULTS,
                       CAST(NULLIF(IN_CHDDOB1, '') AS DATE),
                       CAST(NULLIF(IN_CHDDOB2, '') AS DATE),
                       CAST(NULLIF(IN_CHDDOB3, '') AS DATE),
                       CAST(NULLIF(IN_CHDDOB4, '') AS DATE), IN_CURRENCY)
               END AS PRICETOTAL,
               /* Erster Parameter und IN_CURRENTDATE wie im Original. */
               CASE WHEN L.LEGKEY IS NOT NULL AND A.ITEMKEY IS NOT NULL THEN
                   FUNC_GET_ALLOTMENT2CH(
                       '', L.LEGKEY, 'F', CAST(D.LEGDAY AS VARCHAR(10)),
                       CAST((D.LEGDAY + 1 DAY) AS VARCHAR(10)), IN_CURRENTDATE)
               END AS ALLOTMENT
        FROM LEGTAGE D
        LEFT JOIN LEGS L ON L.TOCODE = D.TOCODE
                        AND L.FLIGHTKEY = D.FLIGHTKEY
                        AND L.LEGKEY = D.LEGKEY
        LEFT JOIN KONTINGENTE A ON A.TOCODE = D.TOCODE
                               AND A.ITEMKEY = D.LEGKEY
                               AND A.ALLOTDATE = D.LEGDAY
    ),
    FORMATE AS
    (
        /* Bestehendes JSON-Format mit Zeichenketten, auch "CO2E":"null".
           XMLATTRIBUTES laesst Attribute mit SQL-NULL wie bisher weg. */
        SELECT B.*,
               '{"LegPrice":"' || COALESCE(B.PRICETOTAL, 0.00)
               || '", "LegAllotment":"' || COALESCE(VARCHAR(B.ALLOTMENT), 'XX')
               || '", "LegKey":"' || REPLACE(REPLACE(COALESCE(VARCHAR(B.LEGKEY), ''), '\', '\\'), '"', '\"')
               || '", "LegDepTS":"' || COALESCE(VARCHAR(B.DEPTS), '')
               || '", "LegArrTS":"' || COALESCE(VARCHAR(B.ARRTS), '')
               || '", "LegCarrier":"' || COALESCE(VARCHAR(B.CARRIER), '')
               || '", "LegFlightNr":"' || COALESCE(VARCHAR(B.FLIGHTNR), '')
               || '", "LegPos":"' || COALESCE(VARCHAR(B.POS), '')
               || '", "LegDep":"' || COALESCE(VARCHAR(B.DEP), '')
               || '", "LegArr":"' || COALESCE(VARCHAR(B.ARR), '')
               || '", "CheckInMinBeforeDep":"' || COALESCE(B.CHECKINMINBEFOREDEP, 0)
               || '", "CheckInTimeDev":"' || COALESCE(B.CHECKINTIMEDEV, 0)
               || '", "Class":"' || REPLACE(REPLACE(COALESCE(VARCHAR(B.CLASS), ''), '\', '\\'), '"', '\"')
               || '", "ClassDesc":"' || REPLACE(REPLACE(COALESCE(VARCHAR(B.CLASSDESC), ''), '\', '\\'), '"', '\"')
               || '", "SeatClass":"' || REPLACE(REPLACE(COALESCE(VARCHAR(B.SEATCLASS), ''), '\', '\\'), '"', '\"')
               || '", "SeatClassNr":"' || COALESCE(VARCHAR(B.SEATCLASSNR), '')
               || '", "CO2E":"' || COALESCE(VARCHAR(B.CO2E), 'null')
               || '"}' AS LEGJSON,
               XMLELEMENT(NAME "Leg", XMLATTRIBUTES(
                   B.PRICETOTAL AS "LegPrice",
                   B.ALLOTMENT AS "LegAllotment",
                   B.LEGKEY AS "LegKey",
                   B.DEPTS AS "LegDepTS",
                   B.ARRTS AS "LegArrTS",
                   B.CARRIER AS "LegCarrier",
                   B.FLIGHTNR AS "LegFlightNr",
                   B.POS AS "LegPos",
                   B.DEP AS "LegDep",
                   B.ARR AS "LegArr",
                   B.CHECKINMINBEFOREDEP AS "CheckInMinBeforeDep",
                   B.CHECKINTIMEDEV AS "CheckInTimeDev",
                   B.CLASS AS "Class",
                   B.CLASSDESC AS "ClassDesc",
                   B.SEATCLASS AS "SeatClass",
                   B.SEATCLASSNR AS "SeatClassNr",
                   B.CO2E AS "CO2E"
               )) AS LEGXML
        FROM LEGDATEN B
    ),
    PRO_FLUG AS
    (
        SELECT B.TOCODE, B.FLIGHTKEY, B.FLIGHTDAY,
               COUNT(*) AS LEGCOUNT,
               MIN(B.DEPTS) AS DEPTS, MAX(B.ARRTS) AS ARRTS,
               SUM(B.PRICETOTAL) AS LEG_SUMME,
               SUM(CASE WHEN B.ALLOTMENT = 'XX' THEN 1 ELSE 0 END) AS COUNTXX,
               SUM(CASE WHEN B.ALLOTMENT = 'RQ' THEN 1 ELSE 0 END) AS COUNTRQ,
               MIN(CASE WHEN ISNUMERIC(B.ALLOTMENT) = 1
                        THEN CAST(B.ALLOTMENT AS INTEGER) ELSE 0 END) AS MINALLOTMENT,
               '{"Legs":[' || LISTAGG(B.LEGJSON, ', ') WITHIN GROUP
                   (ORDER BY B.POS, B.LEGDAY, B.LEGKEY) || ']}' AS LEGJSON,
               XML2CLOB(XMLELEMENT(NAME "Legs",
                   XMLAGG(B.LEGXML ORDER BY B.POS, B.LEGDAY, B.LEGKEY))) AS LEGXML
        FROM FORMATE B
        GROUP BY B.TOCODE, B.FLIGHTKEY, B.FLIGHTDAY
        /* Ablehnung pro Flug, damit ein gesperrtes Leg nicht einfach fehlt. */
        HAVING MAX(B.FEHLT) = 0
           AND (COALESCE(IN_IGNORE_XX, 0) = 0 OR
                (IN_IGNORE_XX = 1 AND
                 MIN(CASE WHEN B.ALLOTMENT <> 'XX' THEN 1 ELSE 0 END) = 1))
           AND (COALESCE(IN_IGNORE_RQ, 0) = 0 OR
                (IN_IGNORE_RQ = 1 AND
                 MIN(CASE WHEN B.ALLOTMENT <> 'RQ' THEN 1 ELSE 0 END) = 1))
           AND (COALESCE(IN_IGNORE_PRICE0, 0) = 0 OR
                (IN_IGNORE_PRICE0 = 1 AND
                 MIN(CASE WHEN B.PRICETOTAL <> 0 THEN 1 ELSE 0 END) = 1))
    ),
    MIT_FLUGPREIS AS
    (
        /* FLUEGE hat jetzt je TOCODE und FLIGHTKEY genau eine Zeile.
           Den Gesamtpreis erst nach der Gruppierung ermitteln (SQL0583N).
           Kein NULLIF direkt um FUNC_FLIGHTPRICING. */
        SELECT F.*, P.FLIGHTDAY, P.LEGCOUNT, P.DEPTS, P.ARRTS, P.LEG_SUMME,
               P.COUNTXX, P.COUNTRQ, P.MINALLOTMENT, P.LEGJSON, P.LEGXML,
               CASE WHEN F.MULTILEG = 1 THEN
                   FUNC_FLIGHTPRICING(
                       F.TOCODE, F.FLIGHTKEY, CAST(P.FLIGHTDAY AS VARCHAR(10)),
                       COALESCE(CAST(NULLIF(IN_CURRENTDATE, '') AS DATE), CURRENT DATE),
                       IN_NRADULTS,
                       CAST(NULLIF(IN_CHDDOB1, '') AS DATE),
                       CAST(NULLIF(IN_CHDDOB2, '') AS DATE),
                       CAST(NULLIF(IN_CHDDOB3, '') AS DATE),
                       CAST(NULLIF(IN_CHDDOB4, '') AS DATE), IN_CURRENCY)
               END AS FLUGPREIS
        FROM PRO_FLUG P
        INNER JOIN FLUEGE F ON F.TOCODE = P.TOCODE AND F.FLIGHTKEY = P.FLIGHTKEY
    ),
    ERGEBNIS AS
    (
        SELECT G.*,
               CASE
                   WHEN G.MULTILEG = 1 AND G.FLUGPREIS <> 0 THEN G.FLUGPREIS
                   WHEN G.MULTILEG IN (0, 1) THEN COALESCE(G.LEG_SUMME, 0)
                   ELSE 0
               END AS GESAMTPREIS
        FROM MIT_FLUGPREIS G
    )
    SELECT E.TOCODE, E.FLIGHTKEY, E.DEP, E.ARR, E.CARRIER, E.FLIGHTNR,
           E.CLASS, E.CLASSDESC, E.SEATCLASS, E.SEATCLASSNR, E.DESTINATIONCODE,
           E.PASSIVE, E.PASSIVEFROMDATE, E.MULTILEG, E.DEPGMTOFFSET, E.ARRGMTOFFSET,
           E.LEGCOUNT AS "FlightLegCount",
           E.DEPTS AS "DepTS",
           E.ARRTS AS "ArrTS",
           E.GESAMTPREIS AS "PriceSum",
           CASE WHEN E.COUNTXX > 0 THEN 'XX'
                WHEN E.COUNTRQ > 0 THEN 'RQ'
                ELSE CAST(E.MINALLOTMENT AS VARCHAR(10))
           END AS "Allotment",
           E.CO2E,
           CAST(E.LEGJSON AS VARCHAR(4000)) AS "LegJson",
           CAST(E.LEGXML AS VARCHAR(4000)) AS "LegXml"
    FROM ERGEBNIS E
    WHERE COALESCE(IN_IGNORE_PRICE0, 0) = 0
       OR (IN_IGNORE_PRICE0 = 1 AND E.GESAMTPREIS <> 0);

    OPEN cursor1;
END P1@
