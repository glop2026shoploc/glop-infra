 
  # Architecture micro-services


## Sommaire

1. [Vue d'ensemble](#1-vue-densemble)
2. [Responsabilités de chaque service](#2-responsabilités-de-chaque-service)
3. [Composants techniques transverses](#3-composants-techniques-transverses)
4. [Interactions entre services](#4-interactions-entre-services)
5. [Choix de communication synchrone / asynchrone](#5-choix-de-communication-synchrone--asynchrone)
6. [Sécurité des échanges](#6-sécurité-des-échanges)
7. [Déploiement](#7-déploiement)
8. [État actuel et limites connues](#8-état-actuel-et-limites-connues)

---

## 1. Vue d'ensemble

ShopLoc permet à des **clients** de commander auprès de **commerçants** locaux, de payer avec un porte-monnaie ou avec des points de fidélité, puis de retirer leur commande en magasin avec un QR code. Un **administrateur** valide les commerces.

L'application est découpée en **5 micro-services métier** (Spring Boot 4, Java 21), un **front** Next.js, une **API Gateway** et des briques d'infrastructure. Chaque service métier a **sa propre base PostgreSQL**, à laquelle aucun autre service n'accède.

```mermaid
flowchart LR
    browser([Navigateur<br/>client / commerçant / admin])
    ign[(API Géoplateforme IGN<br/>géocodage)]
    rnd[(randomuser.me<br/>avatars)]

    subgraph entree [Point d'entrée]
        gw[gateway<br/>Spring Cloud Gateway<br/>:8080]
    end

    front[front<br/>Next.js<br/>:3000]

    subgraph mss [Réseau network-mss]
        users[users<br/>:8081]
        fid[fidelity<br/>:8082]
        stats[statistiques<br/>:8083]
        cmd[commande<br/>:8084]
        cat[catalogue<br/>:8085]
    end

    usersdb[(users-db<br/>PostgreSQL)]
    fiddb[(fidelity-db<br/>PostgreSQL)]
    cmddb[(commande-db<br/>PostgreSQL)]
    catdb[(catalogue-db<br/>PostgreSQL)]
    statsdb[(statistiques-db<br/>PostgreSQL)]
    garage[(Garage<br/>stockage S3)]
    rabbit{{RabbitMQ}}
    eureka[eureka-server<br/>:8761]

    browser -->|HTTPS| caddy[Caddy<br/>proxy HTTPS<br/>:443]
    caddy -->|HTTP| gw
    browser -. autocomplétion adresse .-> ign
    gw -->|/**| front
    gw -->|/api/users/**| users
    gw -->|/api/fidelity/**| fid
    gw -->|/api/statistiques/**| stats
    gw -->|/api/commande/**| cmd
    gw -->|/api/catalogue/**| cat

    front -->|REST + JWT| users
    front -->|REST + JWT| cat
    front -->|REST + JWT| cmd
    front -->|REST + JWT| fid

    users -->|REST, token SERVICE<br/>création / lecture commerce| cat
    users -.->|REST, timeout 2 s| rnd
    cmd -->|REST, JWT relayé<br/>produits et prix| cat
    cmd -->|REST, JWT relayé<br/>solde, débit, crédit de points| fid

    users --- usersdb
    fid --- fiddb
    cmd --- cmddb
    cat --- catdb
    stats --- statsdb
    cat --- garage
    cat -. POC .- rabbit
    cat -. enregistrement .-> eureka
```

Légende :
- trait plein = appel synchrone utilisé dans le code ;
- pointillés = appel externe non bloquant, ou brique en preuve de concept (RabbitMQ, Eureka) ;
- ports indiqués : lancement depuis l'IDE. En Docker, chaque API écoute sur 8080 et se joint par son nom (`catalogue-api:8080`).

---


## 2. Responsabilités de chaque service

| Service | Responsabilité | Données possédées (tables) |
|---|---|---|
| **users** (`/api/users`) | Qui est l'utilisateur : comptes, inscription, connexion, profil. **Émet les JWT.** Référentiel des villes et pays. | `users`, `credentials`, `client`, `employee` (commerçant), `admin`, `city`, `country` |
| **catalogue** (`/api/catalogue`) | Ce qui est vendu, et où : commerces (validation par l'admin), catégories, horaires, produits et lots, favoris, photos. | `shop`, `address`, `category`, `shop_category`, `opening_hours`, `product`, `product_type`, `bundle`, `product_bundle`, `client_shop_favorite`, plus les fichiers dans Garage (S3) |
| **commande** (`/api/commande`) | L'achat : panier, paiement (porte-monnaie ou points), commandes et retrait (QR code, code de retrait), porte-monnaie du client. | `orders` (le panier est une commande au statut « panier »), `order_line`, `order_status`, `wallet`, `transaction`, `transaction_type` |
| **fidelity** (`/api/fidelity`) | Les points : compte de fidélité, gain et dépense de points, récompenses. | `loyalty_account`, `points_transaction`, `transaction_type`, `reward`, `reward_client` |
| **statistiques** | Indicateurs pour les commerçants et l'admin (prévu). | aucune table pour l'instant (la base est prévue dans `glop-infra`) |

**Règles communes à tous les services :**
- **Une base PostgreSQL par service**, dont le schéma est versionné par Flyway. Aucun service ne lit la base d'un autre.
- **Les identifiants qui viennent d'un autre service** (`client_id`, `shop_id`, `product_id`, `city_id`, `order_id`) sont de simples références : il n'y a **pas de clé étrangère** entre les bases. Pour obtenir l'information, on appelle l'API du service propriétaire (voir 4).
- **Chaque service vérifie lui-même le JWT** émis par users (clé partagée `APP_SECRET_KEY`).
### Pourquoi ce découpage

- **Un service par sous-domaine métier**
- **Le commerce a été déplacé de `users` vers `catalogue`** (migration `V0.0.5__move_shop_to_catalogue.sql`). Au départ, `users` stockait la fiche du commerce. On a constaté que le catalogue en avait besoin à chaque lecture de produits et que les horaires et la validation admin étaient de la logique « offre ». Aujourd'hui `users` garde le compte du commerçant et appelle `catalogue` pour créer et lire la fiche commerce.
- **Le porte-monnaie (argent) est dans `commande`, les points dans `fidelity`.** L'argent sert seulement à payer une commande, donc il reste au plus près du paiement et la transaction locale couvre « débit du porte-monnaie + commande payée ». Les points ont leurs propres règles (gain, dépense, récompenses) et pourront venir d'autres sources que les commandes.
- **`statistiques` est séparé** parce que sa charge (lectures agrégées, potentiellement lourdes) et son modèle de données (dénormalisé, orienté analyse) sont très différents des services transactionnels.

---

## 3. Composants techniques transverses

| Composant | Rôle | Où |
|---|---|---|
| **Caddy** (`glop-infra/proxy`) | Reverse proxy sur le serveur : sert le site en **HTTPS** et transmet tout à la gateway. Avec un nom de domaine, il obtient et renouvelle seul un certificat Let's Encrypt ; sur la VM de l'université (IP privée, sans nom de domaine), il utilise un certificat auto-signé (`tls internal`). Choisi plutôt que Nginx : HTTPS automatique, configuration de quelques lignes. | `glop-infra/proxy` |
| **gateway** (Spring Cloud Gateway, WebFlux) | Point d'entrée unique pour le navigateur. Route `/api/<service>/**` vers le service, et `/**` vers le front. Gère le CORS en dev. Les URL des services sont fixées par variables d'environnement (`USERS_URL`, `CATALOGUE_URL`…). | repo `gateway`, `glop-infra/gateway` |
| **front** (Next.js, Feature-Sliced Design) | Interface web. Les appels aux API partent du **serveur Next.js** (`apiFetch`, appelé depuis des Server Actions), qui joint le JWT lu dans le cookie `token`. Deux appels partent du navigateur : les photos des produits (`/api/catalogue/images/{id}`, via la gateway) et l'autocomplétion d'adresse (API IGN). | repo `front` |
| **eureka-server** | Annuaire de services (Spring Cloud Netflix). | repo `eureka-server` |
| **PostgreSQL 17** (×5) | Une base par service, sur un réseau Docker privé `<service>-net` : seule l'API du service peut l'atteindre. Schéma versionné avec **Flyway**, `ddl-auto: none/validate`. | `glop-infra/<service>` |
| **Garage** (stockage objet compatible S3) | Photos des produits et documents justificatifs des commerces. Évite de stocker des binaires dans PostgreSQL. Conteneur privé `catalogue-garage`, joignable seulement par `catalogue-api` : le catalogue lit les photos et les renvoie (`GET /images/{id}`). Les photos livrées avec le code (`catalogue/src/main/resources/images`) y sont envoyées au démarrage. | `catalogue` |
| **Données initiales** (Flyway, scripts `R__…sql`) | `db/data` : contenu du site (commerces, produits, villes, récompenses, client Jean Dupont), chargé dans tous les environnements. `db/testdata` : comptes et commandes de test, chargés seulement en dev (profil `local`). | chaque service |
| **RabbitMQ** | Broker de messages. | `catalogue` (preuve de concept) |
| **Observabilité** : Prometheus, Grafana, Loki (via Alloy), Tempo | Métriques (`/actuator/prometheus`), logs JSON et traces OpenTelemetry. | `glop-infra/observability` (branché sur `catalogue` pour l'instant) |
| **CI** : GitHub Actions réutilisables | `mvn verify` (tests + couverture JaCoCo) ou `npm ci / lint / test / build`, analyse **SonarQube Cloud**, puis construction de l'image. Sur les PR et sur `dev`, l'image est seulement construite ; elle est **publiée sur GHCR** uniquement au merge sur `main` (`latest`, `sha-<commit>`) et sur les tags `vX.Y.Z`. | repo `.github` |

Chaque service tourne dans son conteneur sur le port 8080 en Docker. Les services se joignent par leur nom DNS sur le réseau partagé `network-mss` (`http://catalogue-api:8080`). En local hors Docker, chaque service a son port (8081 à 8085).

---

## 4. Interactions entre services

### 4.1 Matrice des appels

| Appelant → Appelé | Appel | Pourquoi | Authentification |
|---|---|---|---|
| users → catalogue | `POST /shops` | Créer la fiche commerce à l'inscription d'un commerçant | token technique `role=SERVICE` (60 s) |
| users → catalogue | `GET /shops/{id}?requireValidation=false` | Afficher le commerce d'un commerçant, même non validé | token `SERVICE` |
| users → randomuser.me | `GET ?seed={userId}` | Avatar du profil | aucune |
| commande → catalogue | `GET /shops/{id}/products` | Relire nom, prix et stock au moment de l'ajout au panier et du paiement | JWT du client relayé |
| commande → fidelity | `GET /clients/{id}/points` | Solde de points avant un paiement en points | JWT relayé |
| commande → fidelity | `POST /clients/{id}/points/spend` | Débiter les points d'une commande payée en points (rejouer la même commande ne débite pas deux fois) | JWT relayé ; fidelity vérifie que le `clientId` du token est celui de l'URL |
| commande → fidelity | `POST /clients/{id}/points/earn` | Créditer 1 point par euro payé au porte-monnaie | JWT relayé |
| front → toutes les API | REST JSON | Pages et actions utilisateur | JWT du cookie `token` |

La gestion des erreurs et la résilience de chaque appel (codes renvoyés, timeouts, dégradation) sont décrites dans COMMUNICATION.md.

Les dépendances vont toutes dans le même sens : `users → catalogue` et `commande → catalogue / fidelity`. `catalogue` et `fidelity` n'appellent personne, donc **il n'y a pas de cycle**. Les services « fournisseurs » de données de référence (catalogue, fidelity) peuvent démarrer et fonctionner seuls.

### 4.2 Inscription d'un commerçant

```mermaid
sequenceDiagram
    actor C as Commerçant
    participant F as front
    participant U as users
    participant K as catalogue

    C->>F: formulaire d'inscription (adresse géocodée par l'API IGN)
    F->>U: POST /shopkeeper/register
    U->>U: crée le compte (users + credentials)
    U->>K: POST /shops (token SERVICE)
    K-->>U: 201, commerce créé (statut WAITING)
    U->>U: enregistre le commerçant comme propriétaire (employee, rôle OWNER)
    U-->>F: 201 + JWT (commerçant connecté)
    F-->>C: commerce en attente de validation
```

Le commerce est créé avec le statut `WAITING` : il n'apparaît pas aux clients tant qu'un administrateur ne l'a pas validé (4.3). L'inscription est dans une transaction : si catalogue refuse ou ne répond pas, le compte n'est pas créé.

### 4.3 Validation d'un commerce par l'administrateur

```mermaid
sequenceDiagram
    actor A as Administrateur
    participant F as front
    participant K as catalogue

    A->>F: ouvre la liste des commerces à valider
    F->>K: GET /shops/admin/waiting (JWT, rôle ADMIN)
    K-->>F: commerces au statut WAITING
    A->>F: valide (ou refuse) un commerce
    F->>K: PATCH /shops/admin/{id}/status (JWT, rôle ADMIN)
    K-->>F: statut VALIDATED (ou REJECTED)
    F-->>A: commerce validé
```

La validation ne passe que par catalogue : users n'est pas appelé, puisque le compte du commerçant existe déjà. Les routes `/shops/admin/**` sont réservées au rôle `ADMIN` (`@PreAuthorize`).

### 4.4 Paiement d'un panier

```mermaid
sequenceDiagram
    actor Cl as Client
    participant F as front
    participant Cm as commande
    participant K as catalogue
    participant Fi as fidelity

    Cl->>F: valide son panier
    F->>Cm: POST /cart/checkout (JWT)
    Cm->>K: GET /shops/{id}/products (JWT relayé)
    K-->>Cm: prix et stock à jour
    Note over Cm: vérifie le stock, fige les prix dans la commande

    alt Paiement porte-monnaie
        Cm->>Cm: solde du porte-monnaie ≥ total ? sinon erreur
        Cm->>Cm: débit du porte-monnaie + commande PAYÉE (transaction locale)
        Cm->>Fi: POST /clients/{id}/points/earn (1 point par euro)
        Fi-->>Cm: points crédités
        Note over Cm,Fi: si fidelity échoue : erreur journalisée, la commande reste payée
    else Paiement en points
        Cm->>Fi: GET /clients/{id}/points
        Fi-->>Cm: solde de points du client
        Cm->>Cm: solde ≥ points nécessaires ? sinon erreur
        Cm->>Cm: commande PAYÉE (transaction ouverte)
        Cm->>Fi: POST /clients/{id}/points/spend
        Fi-->>Cm: points débités
        Note over Cm,Fi: si fidelity refuse ou ne répond pas : rollback, la commande n'est pas payée
    end

    Cm-->>F: orderId, QR code, code de retrait, points gagnés
    F-->>Cl: commande confirmée
```

Le prix est **relu dans le catalogue au moment du paiement** et recopié dans la ligne de commande : une commande garde le prix réellement payé même si le commerçant change ses tarifs ensuite. `commande` ne garde donc aucune copie permanente du catalogue.

---

## 5. Choix de communication synchrone / asynchrone

### 5.1 Ce qui est synchrone, et pourquoi

Toutes les interactions du MVP sont des **appels REST synchrones** (`RestClient` de Spring 6+), pour trois raisons :

1. **L'utilisateur attend une réponse immédiate.** Au paiement, on doit savoir tout de suite si le stock, le prix et le solde de points sont bons. Un message asynchrone obligerait à afficher « commande en attente » et à gérer une confirmation plus tard.
2. **Cohérence forte sur l'argent et les points.** Débiter des points qui n'existent pas serait une vraie erreur métier. Avec l'appel `spend` placé **en dernier** dans la transaction de `commande`, un refus ou une panne de `fidelity` annule le paiement. On évite ainsi une saga complète pour le MVP.
3. **Simplicité et délai.** Une équipe GLOP, un MVP en quelques semaines : REST + JSON se teste facilement (RestAssured, Testcontainers) et se débogue avec les traces.

**Compromis assumé sur le gain de points.** Le crédit de points (`earn`) est volontairement **non bloquant** : si `fidelity` est en panne, la commande reste payée et l'erreur est journalisée. Perdre quelques points est moins grave que refuser une vente, mais ces points ne sont pas rattrapés automatiquement : c'est le premier flux à passer en asynchrone (5.2).


### 5.2 Ce qui devrait passer en asynchrone (cible)

Une infrastructure RabbitMQ est en place dans `catalogue` (`spring-boot-starter-amqp`, convertisseur JSON, listener et émetteur, tests Testcontainers RabbitMQ). Pour l'instant elle ne transporte que des **messages de test** (`queueTest1`, `queueTest2`). Les flux suivants s'y prêtent, parce que personne n'attend leur résultat :

| Événement | Émetteur | Consommateur(s) | Gain |
|---|---|---|---|
| `OrderPaid` | commande | fidelity (crédit des points), statistiques | plus de points perdus : le message reste dans la file jusqu'au retour de `fidelity` (au moins une fois, idempotence par `orderId`) |
| `OpeningHoursUpdated` | catalogue | service de notification (e-mail aux clients qui ont le commerce en favori) | aujourd'hui `MockNotificationAdapterOut` écrit seulement un log ; l'envoi d'e-mails ne doit pas ralentir la mise à jour des horaires |
| `ShopValidated` | catalogue | users, notification | prévenir le commerçant sans couplage |
| `ProductUpdated`, `OrderPaid`… | catalogue, commande | statistiques | `statistiques` construit ses agrégats sans interroger les bases des autres services |



## 6. Sécurité des échanges

- **`users` émet les JWT** au login (`POST /auth/login`), avec le rôle (`CLIENT`, `MERCHANT`, `ADMIN`). Le front les garde dans un cookie et les joint aux appels.
- **Chaque service vérifie lui-même le JWT** (filtre Spring Security, `jjwt`) avec une clé secrète partagée (`APP_SECRET_KEY`). Pas d'appel à `users` pour valider un token : un service reste utilisable si `users` est en panne.
- **Appel au nom d'un utilisateur** : `commande` **relaie le JWT du client** vers `catalogue` et `fidelity`. Le service appelé applique ses propres droits à l'utilisateur réel.
- **Appel technique** : `users` crée la fiche commerce pendant l'inscription, quand le commerçant n'a pas encore de token. Il génère un **token de service** (`role=SERVICE`, durée de vie 60 s). `catalogue` réserve `POST /shops` à ce rôle.
- La **gateway** ne vérifie pas les tokens : la sécurité est faite dans chaque service. Les bases ne sont pas exposées hors de leur réseau Docker privé.
- **HTTPS** : sur le serveur, Caddy chiffre le trafic entre le navigateur et l'application (mot de passe au login, token à chaque requête). Derrière lui, les échanges restent en HTTP dans le réseau Docker privé.

---

## 7. Déploiement

L'application tourne sur **une seule VM** du cloud OpenStack de l'Université de Lille (Ubuntu 24.04, 8 Go de RAM). Chaque service est un projet Docker Compose distinct, lancé par `glop-infra/up-server.sh` avec les images publiées par la CI sur GHCR.

```mermaid
flowchart LR
    nav([Navigateur<br/>réseau de l'université ou VPN])

    subgraph vm [VM OpenStack 172.28.100.20]
        caddy[proxy Caddy<br/>ports 80 / 443]
        subgraph mss [réseau network-mss]
            gw[gateway :8080]
            front[front :3000]
            apis[users, fidelity, statistiques,<br/>commande, catalogue :8080]
        end
        dbs[(5 PostgreSQL + Garage<br/>réseaux privés &lt;service&gt;-net)]
    end

    ghcr[(GHCR<br/>images Docker)]

    nav -->|HTTPS| caddy
    caddy -->|HTTP| gw
    gw --> front
    gw --> apis
    front --> apis
    apis --- dbs
    ghcr -. docker compose pull .-> vm
```

| Choix | Pourquoi |
|---|---|
| **Une VM plutôt qu'un orchestrateur** (Kubernetes) | Une vingtaine de conteneurs pour un MVP : Docker Compose suffit, se lance avec un script et se comprend sans formation. La découpe en un projet Compose par service garde la possibilité de répartir les services sur plusieurs machines. |
| **Images construites par la CI**, jamais sur la VM | La VM ne compile rien : elle télécharge une image déjà testée. On sait exactement quelle version tourne (`sha-<commit>`), et on peut revenir à une version précédente en changeant `TAG`. |


---

## 8. État actuel et limites connues

On préfère lister ici ce qui n'est pas terminé plutôt que décrire une architecture idéale.

| Sujet | État | Suite prévue |
|---|---|---|
| **`statistiques`** | squelette Spring Boot sans code métier ni base. | alimenter par événements (voir 5.2) |
| **Découverte de services (Eureka)** | `eureka-server` existe et `catalogue` s'y enregistre, mais `commande` l'a désactivé (`eureka.client.enabled: false`) et la gateway utilise des URL fixes. Seul un endpoint de test (`/commandes/test-catalogue`) passe par `@LoadBalanced`. En Docker, le DNS du réseau `network-mss` suffit. | soit généraliser (`lb://` dans la gateway), soit retirer Eureka |
| **RabbitMQ** | preuve de concept dans `catalogue` (files de test), pas encore dans `glop-infra`. | premier flux réel : `OrderPaid` → fidelity |
| **Résilience** | seul l'appel à randomuser.me a des timeouts explicites. Les appels entre services utilisent les timeouts par défaut, sans retry ni circuit breaker. Les erreurs distantes sont traduites en exceptions métier, et le gain de points se dégrade sans bloquer. | timeouts sur tous les `RestClient`, Resilience4j (retry sur les `GET`, circuit breaker vers `fidelity` et `catalogue`) |
| **Notifications** | `MockNotificationAdapterOut` : un log à la place de l'e-mail. | service de notification asynchrone |
| **Observabilité** | métriques, logs et traces branchés sur `catalogue` uniquement. Dans `catalogue/application.yml`, les blocs `management:` et `eureka:` sont indentés sous `spring:` : ils sont ignorés, donc `/actuator/prometheus` n'est pas exposé et Prometheus ne reçoit rien. | remonter ces blocs à la racine du fichier, puis étendre aux autres services |
| **Certificat HTTPS** | auto-signé : avertissement du navigateur à la première visite. | nom de domaine pointant vers une IP publique, puis certificat Let's Encrypt (un email dans `CADDY_TLS`) |
| **Adresse du site dans le front** | l'IP du serveur est écrite dans `allowedOrigins` (`next.config.ts`), lu au build de l'image : changer d'adresse demande de republier le front. | à remplacer par le nom de domaine le jour où il existe |
| **Haute disponibilité** | une seule VM, une seule instance de chaque service : une panne de la VM arrête tout le site. | acceptable pour le MVP ; plusieurs instances derrière la gateway (Eureka + `lb://`) si besoin |
