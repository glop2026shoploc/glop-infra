# RUN

Ce document explique comment lancer **toute l'application** (5 micro-services, leurs bases, Garage, le front, la gateway et, sur le serveur, le proxy HTTPS Caddy) avec Docker Compose, ou en lançant chaque service depuis son repo.

> Le dépôt `glop-infra` ne contient pas de code applicatif. Il lance les **images publiées par la CI** sur GHCR (`ghcr.io/glop2026shoploc/<service>`). Rien n'est compilé ici.

## Sommaire

1. [Prérequis](#1-prérequis)
2. [Les trois façons de lancer le projet](#2-les-trois-façons-de-lancer-le-projet)
3. [Façon 1 : tous les services depuis leur repo](#3-façon-1--tous-les-services-depuis-leur-repo)
4. [Façon 2 : tout le projet en local avec `glop-infra`](#4-façon-2--tout-le-projet-en-local-avec-glop-infra)
   - [Lancer](#41-lancer-avec-up-localsh) · [Ce qui est lancé](#42-ce-qui-est-lancé) · [Ordre de démarrage et dépendances](#43-ordre-de-démarrage-et-dépendances) · [Ports et URL](#44-ports-et-url) · [Configuration](#45-configuration-env) · [Vérifier](#46-vérifier-que-tout-fonctionne) · [Arrêter, mettre à jour](#47-arrêter-mettre-à-jour-réinitialiser)
5. [Façon 3 : le serveur](#5-façon-3--le-serveur)

---

## 1. Prérequis

| Outil | Version | Vérifier |
|---|---|---|
| Docker (Docker Desktop sous Windows/macOS), **démarré** | récent | `docker --version` |
| Docker Compose | v2 | `docker compose version` |
| Git | — | `git --version` |
| Terminal bash | Linux, macOS, Git Bash ou WSL | — |
| *Pour développer un service back* : JDK | 21 | `java -version` |
| *Pour développer le front* : Node.js | 22 | `node -v` |

Il faudra cloner tous les repository suivant pour que le MVP de l'application fonctionne
```
glop/
├── glop-infra/
├── users/  fidelity/  statistiques/  commande/  catalogue/
├── front/  gateway/  eureka-server/
└── .github/ -- workflows CI partagés
```

---


## 2. Les trois façons de lancer le projet

| | Pour quoi faire | Comment | Adresse |
|---|---|---|---|
| **1. Tous les services depuis leur repo** | développer : on modifie le code et on relance aussitôt | dans chaque repo : IntelliJ (ou `./mvnw spring-boot:run`), et `npm run dev` pour le front | http://localhost:3000 |
| **2. Tout le projet en local (`glop-infra`)** | faire tourner **toute** l'application sur sa machine, avec les images publiées par la CI (code de `main`) | dans le dossier `glop-infra` : `./up-local.sh` | http://localhost:8080 |
| **3. Le serveur** | l'application déployée, utilisée pour la démonstration | sur la VM OpenStack, dans le dossier `glop-infra` : `./up-server.sh` | https://172.28.100.20 |

---

### 2.1 Remplir les `.env`

Chaque service lit sa configuration dans un fichier `.env`, créé à partir de `.env.example`. Les `.env` sont dans le `.gitignore` : ils restent sur la machine et **ne sont jamais commités**.

#### Façon 1 : `.env` des repos

Dans les repos **users, catalogue, commande et fidelity** :

| Variable | Valeur | À faire |
|---|---|---|
| `APP_SECRET_KEY` | clé de signature des JWT, **la même dans les 4 repos**, au moins 32 caractères | à générer (ci-dessous) |
| `spring.profiles.active` | `local` : charge les comptes de test | déjà rempli |

Depuis le dossier `glop/` qui contient tous les repos :

```bash
KEY=$(openssl rand -base64 48 | tr -d '\n')
for s in users catalogue commande fidelity; do
  [ -f "$s/.env" ] || cp "$s/.env.example" "$s/.env"
  grep -v '^APP_SECRET_KEY=' "$s/.env" > "$s/.env.tmp"
  echo "APP_SECRET_KEY=$KEY" >> "$s/.env.tmp"
  mv "$s/.env.tmp" "$s/.env"
done
```

#### Façons 2 et 3 : `.env` de `glop-infra`

Un `.env` par dossier de `glop-infra`. Les valeurs sont les mêmes en local et sur le serveur, sauf trois :

| Variable | Dossier(s) | En local (façon 2) | Sur le serveur (façon 3) |
|---|---|---|---|
| `APP_SECRET_KEY` | users, catalogue, commande, fidelity | à générer, la même dans les 4 | à générer, **une autre** que celle du local |
| `GARAGE_ACCESS_KEY` | catalogue | à générer : `GK` + 32 caractères hexa | idem |
| `GARAGE_SECRET_KEY`, `GARAGE_RPC_SECRET` | catalogue | à générer : 64 caractères hexa | idem |
| `DB_PASSWORD` | les 5 services back | `change-moi` suffit | **à changer** |
| `CATALOGUE_PUBLIC_URL` | catalogue | `http://localhost:8080/api/catalogue` (déjà rempli) | `https://172.28.100.20/api/catalogue` |
| `SITE_ADDRESS`, `CADDY_TLS` | proxy | `localhost`, `internal` (déjà rempli, facultatif) | `172.28.100.20`, `internal` |
| `TAG`, `DB_USER`, `DB_URL` | tous | déjà rempli | déjà rempli |

Depuis le dossier `glop-infra` :

```bash
# Créer les .env à partir des modèles
for s in users fidelity statistiques commande catalogue front gateway; do
  [ -f "$s/.env" ] || cp "$s/.env.example" "$s/.env"
done

# Remplace (ou ajoute) une variable dans un .env
set_var() { grep -v "^$2=" "$1/.env" > "$1/.env.tmp"; echo "$2=$3" >> "$1/.env.tmp"; mv "$1/.env.tmp" "$1/.env"; }

# Clé JWT : la même dans les 4 services
KEY=$(openssl rand -base64 48 | tr -d '\n')
for s in users catalogue commande fidelity; do set_var $s APP_SECRET_KEY "$KEY"; done

# Garage (photos du catalogue)
set_var catalogue GARAGE_ACCESS_KEY "GK$(openssl rand -hex 16)"
set_var catalogue GARAGE_SECRET_KEY "$(openssl rand -hex 32)"
set_var catalogue GARAGE_RPC_SECRET "$(openssl rand -hex 32)"
```

Sur le serveur, il faut en plus changer `DB_PASSWORD`, `CATALOGUE_PUBLIC_URL` et `proxy/.env` : voir 5.5.

> `DB_PASSWORD` et les clés Garage servent à **créer** la base et le stockage au premier lancement : les changer ensuite ne modifie pas ce qui existe déjà (il faut réinitialiser, voir 4.7). Changer `APP_SECRET_KEY` invalide seulement les tokens déjà émis : il suffit de se reconnecter.

---

## 3. Façon 1 : tous les services depuis leur repo

Chaque service est lancé depuis son propre repo. Les services s'appellent entre eux sur `localhost:<port>`, et le front appelle directement les API sur `localhost:8081` à `8085` : la gateway n'est pas nécessaire.

### Lancer

Pour le MVP, lancer **catalogue, fidelity, users, commande**, puis le **front**, dans cet ordre (d'abord les services qui n'appellent personne, voir 4.3) :

```bash
# Dans chaque repo back (ou Run dans IntelliJ)
cd catalogue
./mvnw spring-boot:run

# Front
cd front
npm install
npm run dev
```

Une fois tout lancé, l'application est disponible sur **http://localhost:3000**.

- **Docker doit tourner** : au démarrage de chaque service, `spring-boot-docker-compose` lance automatiquement sa base de dev, définie dans le `compose.yaml` du repo (et, pour `catalogue`, Garage et RabbitMQ). Aucun `docker compose up` à faire.
- **Le `.env` est obligatoire** : voir 2.1.
- Avec le profil `local` (`spring.profiles.active=local` dans le `.env`), chaque service charge aussi ses données de test (`db/testdata`) : comptes `client@lille.fr`, `meert@test.fr`, `admin@test.fr`, mot de passe `Motdepasse1!`.
- **Un service ne doit tourner qu'une fois** : ne pas lancer en même temps le même service avec `glop-infra` (façon 2), sinon les ports entrent en conflit.

### Ports

Chaque repo de service a un `compose.yaml` **de dev** qui ne lance que sa base, sur un autre port que `glop-infra`, pour ne pas entrer en conflit :

| Service | Port de l'API | PostgreSQL de dev |
|---|---|---|
| users | 8081 | `localhost:5432` |
| fidelity | 8082 | `localhost:5433` |
| statistiques| 8083 | `localhost:5434` |
| commande | 8084 | `localhost:5435` |
| catalogue | 8085 | `localhost:5436` (+ Garage `3900`, RabbitMQ `5672` / `15672`) |
| eureka-server *(facultatif)* | 8761 | — |
| gateway *(facultatif)* | 8080 | — |
| front (`npm run dev`) | 3000 | — |

### Tests

```bash
./mvnw test        # dans chaque repo back : doit être vert (Testcontainers : Docker doit tourner)
npm run lint && npm run test:e2e   # front (tests Playwright)
```

---

## 4. Façon 2 : tout le projet en local avec `glop-infra`

### 4.1 Lancer avec `up-local.sh`

#### Première fois

```bash
# 1. Cloner
git clone https://github.com/glop2026shoploc/glop-infra.git
cd glop-infra

# 2. Créer et remplir les .env : voir 2.1

# 3. Se connecter au registre d'images (une seule fois par machine)
docker login ghcr.io
#    Username : ton pseudo GitHub
#    Password : un token GitHub « classic » avec uniquement le droit read:packages (voir ci-dessous)

# 4. Lancer tout
./up-local.sh
```

**Créer le token GitHub pour `docker login`** (une seule fois) :

1. Sur GitHub : photo de profil → **Settings** → **Developer settings** → **Personal access tokens** → **Tokens (classic)** → **Generate new token (classic)**.
2. Lui donner un nom (par exemple `ghcr-glop`) et une date d'expiration.
3. Cocher **uniquement `read:packages`** : il suffit pour télécharger les images, et ne permet ni de modifier le code ni de publier.
4. **Generate token**, puis copier le token tout de suite : GitHub ne l'affiche qu'une fois.
5. Le coller comme mot de passe dans `docker login ghcr.io`. Docker le retient : pas besoin de le refaire ensuite sur cette machine.

L'application est ensuite disponible sur **http://localhost:8080** (gateway). Le premier lancement prend quelques minutes, le temps de télécharger les images.

#### Ce que fait le script

1. crée le réseau `network-mss` s'il n'existe pas ;
2. pour chaque service, dans l'ordre `users fidelity statistiques commande catalogue front gateway` :
   - vérifie que `<service>/.env` existe (sinon s'arrête avec un message) ;
   - `docker compose pull` : télécharge l'image du `TAG` demandé ;
   - `docker compose up -d` avec `docker-compose.yml` **et** `compose.local.yaml` : crée le réseau privé et le volume, démarre PostgreSQL, **attend qu'il soit `healthy`**, puis démarre l'API. Les ports sont ouverts sur `127.0.0.1` uniquement (4.4).

Tout tourne en arrière-plan avec `restart: unless-stopped`.

#### Lancer une partie des services

```bash
./up-local.sh catalogue users     # seulement ceux-là
./down-local.sh catalogue         # en arrêter un
./down-local.sh                   # tout arrêter (données conservées)
```

### 4.2 Ce qui est lancé

Chaque service a **son propre projet Compose** (`glop-<service>`), dans son dossier : `docker-compose.yml` (commun local et serveur) et `compose.local.yaml` (ports ouverts sur `127.0.0.1` en local uniquement).

```mermaid
flowchart TB
    nav([Navigateur]) -->|localhost:8080| gw

    subgraph mss [réseau partagé network-mss]
        gw[gateway]
        front[front]
        uapi[users-api]
        fapi[fidelity-api]
        sapi[statistiques-api]
        capi[commande-api]
        kapi[catalogue-api]
    end

    subgraph un [users-net]
        udb[(users-db)]
    end
    subgraph fn [fidelity-net]
        fdb[(fidelity-db)]
    end
    subgraph sn [statistiques-net]
        sdb[(statistiques-db)]
    end
    subgraph cn [commande-net]
        cdb[(commande-db)]
    end
    subgraph kn [catalogue-net]
        kdb[(catalogue-db)]
        kg[(catalogue-garage<br/>S3)]
    end

    uapi --- udb
    fapi --- fdb
    sapi --- sdb
    capi --- cdb
    kapi --- kdb
    kapi --- kg
```

| Projet Compose | Conteneurs | Image | Volume |
|---|---|---|---|
| `glop-users` | `users-api`, `users-db` | `users`, `postgres:17-alpine` | `users-db-data` |
| `glop-fidelity` | `fidelity-api`, `fidelity-db` | `fidelity`, `postgres:17-alpine` | `fidelity-db-data` |
| `glop-statistiques` | `statistiques-api`, `statistiques-db` | `statistiques`, `postgres:17-alpine` | `statistiques-db-data` |
| `glop-commande` | `commande-api`, `commande-db` | `commande`, `postgres:17-alpine` | `commande-db-data` |
| `glop-catalogue` | `catalogue-api`, `catalogue-db`, `catalogue-garage` | `catalogue`, `postgres:17-alpine`, `dxflrs/garage:v2.4.1` | `catalogue-db-data`, `catalogue-garage-meta`, `catalogue-garage-data` |
| `glop-front` | `front` | `front` | — |
| `glop-gateway` | `gateway` | `gateway` | — |

- **Réseaux** : chaque base est sur un réseau privé `<service>-net`, que seule l'API du service rejoint. Les API, le front et la gateway partagent le réseau externe **`network-mss`** et s'appellent par leur nom (`http://catalogue-api:8080`).
- **Dans les conteneurs**, toutes les API écoutent sur le port **8080** (`SERVER_PORT=8080`) et gardent leur `context-path` (`/api/users`, `/api/catalogue`…).
- **Schéma des bases** : créé et mis à jour par **Flyway** au démarrage de chaque API. Aucune commande SQL à lancer à la main.

### 4.3 Ordre de démarrage et dépendances

#### Dépendances au démarrage

La **seule** dépendance imposée par Compose : dans chaque service, la base PostgreSQL doit être prête (`healthy`) avant que l'API démarre.

Il n'y a **pas** de `depends_on` entre services : aucun service n'appelle un autre au démarrage, uniquement pendant le traitement d'une requête. Les services peuvent donc démarrer dans n'importe quel ordre sans planter.

#### Dépendances à l'exécution

Pour qu'une fonctionnalité marche, les services qu'elle appelle doivent tourner :

| Fonctionnalité | Services nécessaires |
|---|---|
| Se connecter, voir son profil | gateway, front, users |
| Inscription d'un commerçant | gateway, front, users, **catalogue** |
| Liste des commerces, produits, horaires, validation admin | gateway, front, catalogue |
| Panier, paiement, commandes, porte-monnaie | gateway, front, commande, **catalogue**, **fidelity** |
| Compte de fidélité | gateway, front, fidelity |

#### Ordre recommandé

Si on lance les services un par un, on suit le sens des dépendances. Ce sont d'abord ceux qui n'appellent personne, puis ceux qui les appellent, et enfin les points d'entrée :

```
1. catalogue, fidelity          (n'appellent aucun autre service)
2. users, commande, statistiques
3. front
4. gateway                      (point d'entrée : en dernier, tout est routable)
5. proxy                        (serveur seulement : HTTPS devant la gateway)
```

```bash
./up-local.sh catalogue fidelity
./up-local.sh users commande statistiques
./up-local.sh front gateway
```

`./up-local.sh` sans argument fonctionne aussi : l'ordre du script est différent, mais il est sans conséquence, puisque rien n'est appelé au démarrage.

### 4.4 Ports et URL

#### Lancement avec `glop-infra` (local)

Les ports ne sont ouverts que sur `127.0.0.1` (`compose.local.yaml`).

| Service | URL directe | Via la gateway | Swagger UI | PostgreSQL |
|---|---|---|---|---|
| **gateway** | http://localhost:8080 | — | — | — |
| front | http://localhost:3000 | http://localhost:8080/ | — | — |
| users | http://localhost:8081/api/users | http://localhost:8080/api/users | `/api/users/swagger-ui.html` | `localhost:5441` |
| fidelity | http://localhost:8082/api/fidelity | http://localhost:8080/api/fidelity | `/api/fidelity/swagger-ui.html` | `localhost:5442` |
| statistiques | http://localhost:8083 | http://localhost:8080/api/statistiques | — | `localhost:5443` |
| commande | http://localhost:8084/api/commande | http://localhost:8080/api/commande | `/api/commande/swagger-ui.html` | `localhost:5444` |
| catalogue | http://localhost:8085/api/catalogue | http://localhost:8080/api/catalogue | `/api/catalogue/swagger-ui.html` | `localhost:5445` |
| Prometheus | http://localhost:9090 | — | — | — |
| Grafana  | http://localhost:3001 | — | — | — |
| Caddy *(optionnel, `./up-local.sh proxy`)* | https://localhost:8443 (certificat auto-signé) | — | — | — |

Pour se connecter à une base (DBeaver, IntelliJ), l'utilisateur et le mot de passe sont ceux de `<service>/.env`.

### 4.5 Configuration (`.env`)

Un fichier `.env` par dossier de service, créé à partir de `.env.example`. Les `.env` sont dans le `.gitignore` et **ne doivent jamais être commités**. Pour générer les valeurs : voir 2.1. Ce tableau explique le **rôle** de chaque variable.

| Variable | Services | Rôle |
|---|---|---|
| `TAG` | tous | Version de l'image : `latest` (dernier `main`), `sha-<commit>` ou `X.Y.Z` (tag Git) |
| `DB_USER`, `DB_PASSWORD` | users, fidelity, statistiques, commande, catalogue | Identifiants PostgreSQL. Ils servent à **créer** la base au premier lancement, puis à s'y connecter |
| `DB_URL` | catalogue | URL JDBC (`jdbc:postgresql://catalogue-db:5432/catalogue`) |
| `GARAGE_ACCESS_KEY`, `GARAGE_SECRET_KEY` | catalogue | Clé S3 créée par Garage au premier démarrage et utilisée par `catalogue-api`. `GK` + 32 caractères hexa / 64 caractères hexa (`openssl rand -hex 32`) |
| `GARAGE_RPC_SECRET` | catalogue | Secret interne de Garage, 64 caractères hexa (`openssl rand -hex 32`) |
| `CATALOGUE_PUBLIC_URL` | catalogue | Adresse du catalogue vue **par le navigateur**, pour les liens des photos. En local : `http://localhost:8080/api/catalogue`. Sur le serveur : `https://<SITE_ADDRESS>/api/catalogue` (même adresse que le site) |
| `APP_SECRET_KEY` | users, catalogue, commande, fidelity | Clé de signature des JWT, **identique dans tous les services**. Au moins 32 caractères (HMAC-SHA256) |
| `GRAFANA_PASSWORD` | observability | Mot de passe `admin` de Grafana |
| `SITE_ADDRESS`, `CADDY_TLS` | proxy | Adresse du site et type de certificat HTTPS (section 5) |

> Changer `DB_PASSWORD` après le premier lancement ne change pas le mot de passe dans une base déjà créée. Il faut alors réinitialiser la base (4.7).

### 4.6 Vérifier que tout fonctionne

```bash
docker ps --format 'table {{.Names}}\t{{.Status}}'
```

Chaque service back doit afficher deux conteneurs, `glop-<service>-<service>-api-1` et `glop-<service>-<service>-db-1`, la base étant `(healthy)`. `catalogue` a en plus `glop-catalogue-catalogue-garage-1`.

```bash
docker logs -f glop-catalogue-catalogue-api-1     # logs d'un service
```

À ouvrir dans le navigateur (adresses publiques, sans token) :

| Adresse | Attendu |
|---|---|
| http://localhost:8080/actuator/health | gateway : `{"status":"UP"}` |
| http://localhost:8080/api/catalogue/categories | liste des catégories : toute la chaîne gateway → catalogue → base fonctionne |
| http://localhost:8081/api/users/swagger-ui/index.html | Swagger de users |
| http://localhost:8082/api/fidelity/swagger-ui/index.html | Swagger de fidelity |
| http://localhost:8084/api/commande/swagger-ui/index.html | Swagger de commande |

Les autres routes des API demandent un token : ouvertes à la main, elles répondent `401 Unauthorized`, ce qui montre que la requête est bien arrivée jusqu'au service.

Le message `Successfully applied N migrations` dans les logs d'une API confirme que Flyway a bien créé ou mis à jour son schéma.

Dans le navigateur, sur http://localhost:8080 (en HTTPS sur le serveur) :
- la page du commerce **Meert** affiche ses produits avec leurs photos (contenu de `db/data`, photos de `catalogue/src/main/resources/images`) ;
- on peut se connecter avec **`jean.dupont@shoploc.fr`**  -- MDP : **Jd-QpHQ1I1URU1gtb!** : 30 € dans le portefeuille, 60 points de fidélité.

#### A l'avenir : 

Pour tester l'api plus facilement il faudrait pouvoir avoir une collection Bruno


### 4.7 Arrêter, mettre à jour, réinitialiser

| Besoin | Commande |
|---|---|
| Tout arrêter (**données conservées**) | `./down-local.sh` |
| Arrêter un service | `./down-local.sh users` |
| Récupérer les dernières images de `main` | `./up-local.sh` (pull, puis recrée seulement ce qui a changé) |
| Utiliser une version précise | dans `<service>/.env` : `TAG=sha-a1b2c3d` ou `TAG=1.2.0`, puis `./up-local.sh <service>` |
| Prendre en compte un `.env` ou un `docker-compose.yml` modifié | `./up-local.sh <service>` (le conteneur est recréé) |
| Prendre en compte un fichier de configuration monté modifié (`proxy/Caddyfile`, `catalogue/garage.toml`, `observability/*.yml`) | `docker restart <conteneur>` : `up-local.sh` ne recrée pas le conteneur, car ni l'image ni le compose n'ont changé |

Avec `restart: unless-stopped`, les conteneurs encore lancés à la fermeture du PC redémarrent au prochain démarrage de Docker.

---

## 5. Façon 3 : le serveur

L'application déployée est accessible sur **https://172.28.100.20**, depuis le réseau de l'université ou avec le VPN. Le certificat est auto-signé : accepter l'avertissement du navigateur à la première visite.

La suite retrace, dans l'ordre, la mise en place du serveur. Elle sert aussi de procédure pour réinstaller une VM.

### 5.1 Créer la VM sur OpenStack

Sur le cloud OpenStack de l'Université de Lille :

- **Instance** : Ubuntu 24.04. Gabarit avec **8 Go de RAM** : avec 4 Go, la VM ne suffisait pas pour la vingtaine de conteneurs (dont 6 JVM).
- **Paire de clés** : générée par OpenStack ; la clé privée est enregistrée dans `~/.ssh/` avec `chmod 400`.
- **Groupe de sécurité** : ports **22** (SSH), **80** (HTTP) et **443** (HTTPS) ouverts.
- **Adresse obtenue** : `172.28.100.20`, une IP **privée**, joignable seulement depuis le réseau de l'université ou avec le VPN.

### 5.2 Se connecter

```bash
ssh -i ~/.ssh/<clé> ubuntu@172.28.100.20
```

### 5.3 Installer Docker

```bash
sudo apt update && sudo apt install -y docker.io docker-compose-v2
sudo usermod -aG docker ubuntu        # puis se déconnecter / reconnecter
docker run --rm hello-world           # vérification
```

### 5.4 Récupérer `glop-infra`

Le réseau de l'université bloque le port 22 **sortant** : on clone en HTTPS, pas en SSH.

```bash
git clone https://github.com/glop2026shoploc/glop-infra.git
cd glop-infra
chmod +x *.sh
```

### 5.5 Remplir les `.env`

```bash
for s in users fidelity statistiques commande catalogue front gateway proxy; do
  cp -n "$s/.env.example" "$s/.env"
done
```

Puis, pour les secrets (générés sur la VM, jamais commités) :

```bash
# Clé JWT : la même dans users, catalogue, commande et fidelity
KEY=$(openssl rand -base64 48 | tr -d '\n')
for s in users catalogue commande fidelity; do
  sed -i '/^APP_SECRET_KEY=/d' $s/.env && echo "APP_SECRET_KEY=$KEY" >> $s/.env
done

# Garage (stockage des photos du catalogue)
sed -i '/^GARAGE_/d;/^CATALOGUE_PUBLIC_URL=/d' catalogue/.env
echo "GARAGE_ACCESS_KEY=GK$(openssl rand -hex 16)" >> catalogue/.env
echo "GARAGE_SECRET_KEY=$(openssl rand -hex 32)"   >> catalogue/.env
echo "GARAGE_RPC_SECRET=$(openssl rand -hex 32)"   >> catalogue/.env
echo "CATALOGUE_PUBLIC_URL=https://172.28.100.20/api/catalogue" >> catalogue/.env

# Proxy HTTPS (voir 5.7)
printf 'SITE_ADDRESS=172.28.100.20\nCADDY_TLS=internal\n' > proxy/.env
```

```bash
# Mots de passe des bases (un différent par service)
for s in users fidelity statistiques commande catalogue; do
  sed -i '/^DB_PASSWORD=/d' $s/.env && echo "DB_PASSWORD=$(openssl rand -hex 16)" >> $s/.env
done
```

À faire **avant le premier lancement** : le mot de passe sert à créer la base. Le changer ensuite ne modifie pas une base déjà créée (il faut la réinitialiser, voir 4.7).

Pour vérifier qu'aucune variable ne manque :

```bash
for s in users fidelity statistiques commande catalogue front gateway proxy; do
  missing=$(comm -23 <(grep -oE '^[A-Z_]+' $s/.env.example | sort) <(grep -oE '^[A-Z_]+' $s/.env | sort))
  [ -n "$missing" ] && echo "$s : il manque $missing"
done
```

### 5.6 Lancer avec `up-server.sh`

```bash
docker login ghcr.io                  # token GitHub avec uniquement read:packages
./up-server.sh                        # tous les services
./up-server.sh catalogue              # un seul
```

Différences avec `up-local.sh` :

- les `compose.local.yaml` ne sont **pas** utilisés : aucune API, ni le front, ni la gateway, ni aucune base n'est exposée ;
- le **proxy Caddy** (`proxy/`) est lancé en plus. C'est le seul conteneur exposé (ports **80 et 443**, `proxy/compose.server.yaml`) :

  ```
  navigateur ──HTTPS 443──► Caddy ──HTTP──► gateway:8080 ──► front / API
  ```

### 5.7 Rendre le site accessible en HTTPS par son IP

La VM n'a pas de nom de domaine et son IP est privée : Let's Encrypt ne peut pas la joindre. On utilise donc un **certificat auto-signé**.

| Situation | `SITE_ADDRESS` | `CADDY_TLS` | Résultat |
|---|---|---|---|
| **VM de l'université** (notre cas) | `172.28.100.20` | `internal` | chiffré, avertissement du navigateur à accepter une fois |
| IP publique sans nom de domaine | `1-2-3-4.sslip.io` (pour `1.2.3.4`) | un email | vrai certificat Let's Encrypt |
| Nom de domaine | `shoploc.mon-domaine.fr` | un email | vrai certificat Let's Encrypt, renouvelé automatiquement |


### 5.8 Vérifier

```bash
docker ps --format "table {{.Names}}\t{{.Status}}"       # tout Up, bases et gateway (healthy)
curl -k -o /dev/null -w "%{http_code}\n" https://172.28.100.20/   # 200 ou 307
free -h                                                    # "available" ne doit pas tomber vers 0
```

Puis, depuis un poste du réseau de l'université : **https://172.28.100.20**, accepter l'avertissement du certificat, créer un compte et se connecter.

### 5.9 Mettre à jour

Les images sont publiées par la CI à chaque merge sur `main` (`latest` et `sha-<commit>`) et à chaque tag `vX.Y.Z`.

| Ce qui a changé | Commande sur la VM |
|---|---|
| Nouvelle version d'un service (merge sur `main`, CI terminée) | `./up-server.sh <service>` |
| Un `docker-compose.yml` ou un script de `glop-infra` | `git pull` puis `./up-server.sh <service>` |
| Un `.env` | `./up-server.sh <service>` |
| Un fichier de configuration monté (`proxy/Caddyfile`, `catalogue/garage.toml`…) | `git pull` puis `docker restart <conteneur>` |

Ne pas modifier à la main les fichiers suivis par git sur la VM : le `git pull` suivant serait refusé. Toute modification passe par une PR sur `glop-infra`. Seuls les `.env` sont propres à la machine.
