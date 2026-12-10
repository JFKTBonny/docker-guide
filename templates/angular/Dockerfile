# Build stage
FROM node:24-alpine AS build

WORKDIR /app

COPY package*.json ./
RUN npm ci

COPY . .
RUN npm run build

# Serve stage
# Unprivileged nginx: runs as user nginx (UID 101) and listens on 8080, not 80
FROM nginxinc/nginx-unprivileged:alpine

# Replace "my-app" with your project name from angular.json
COPY --from=build /app/dist/my-app/browser /usr/share/nginx/html
COPY nginx.conf /etc/nginx/conf.d/default.conf

USER 101

EXPOSE 8080

CMD ["nginx", "-g", "daemon off;"]
