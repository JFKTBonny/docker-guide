# syntax=docker/dockerfile:1

FROM node:24-alpine AS base
WORKDIR /app
COPY package*.json ./

# ---------- Development: all dependencies, dev server ----------
FROM base AS dev
RUN --mount=type=cache,target=/root/.npm npm ci
COPY . .
RUN chown -R node:node /app
USER node
CMD ["npm", "run", "dev"]

# ---------- Production: build, then only runtime dependencies ----------
FROM base AS build
RUN --mount=type=cache,target=/root/.npm npm ci
COPY . .
RUN npm run build

FROM base AS prod
ENV NODE_ENV=production
RUN --mount=type=cache,target=/root/.npm npm ci --omit=dev
COPY --from=build --chown=node:node /app/dist ./dist
USER node
EXPOSE 3000
CMD ["node", "dist/server.js"]
